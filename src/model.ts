export type ToolCall = {
  id: string;
  type: string;
  function: { name: string; arguments: string };
};

// A user message with images is a list of parts; the provider takes images as data: URLs.
export type Part = { type: "text"; text: string } | { type: "image_url"; image_url: { url: string } };

export type Message = {
  role: "system" | "user" | "assistant" | "tool";
  content?: string | Part[];
  tool_calls?: ToolCall[];
  tool_call_id?: string;
  // DeepSeek's thinking and its web searches, passed back unchanged within the task as the provider requires.
  reasoning_content?: string;
  server_tool_calls?: unknown[];
};

// A web page the answer cites, from the provider's own search.
export type Link = { url: string; title: string };

// One step of the provider's search, as the conversation shows it.
export type Search = { name: string; subject: string };

type Action = { type?: string; queries?: string[]; url?: string; pattern?: string };
type Source = { url?: string; title?: string | null };

export type Tool = {
  type: "function";
  function: { name: string; description: string; parameters: object };
};

export const tool = (name: string, description: string, required: string[], properties: object): Tool =>
  ({ type: "function", function: { name, description, parameters: { type: "object", required, additionalProperties: false, properties } } });

type Chunk = {
  error?: unknown;
  usage?: Record<string, unknown> | null;
  choices?: {
    finish_reason?: string | null;
    server_tool_event?: { type?: string; call?: { action?: Action } };
    delta?: {
      content?: string;
      reasoning_content?: string;
      server_tool_calls?: { calls?: { sources?: Source[]; page?: Source }[] }[];
      annotations?: { url_citation?: Source }[];
      tool_calls?: (Partial<Omit<ToolCall, "function">> & {
        index: number;
        function?: Partial<ToolCall["function"]>;
      })[];
    };
  }[];
};

const retryDelays = [1_000, 2_000, 4_000];

const searchStep = ({ type, queries, url, pattern }: Action): Search | undefined =>
  type === "search" ? { name: "搜索", subject: (queries ?? []).join(" / ") }
  : type === "open_page" || type === "read_link" ? { name: "打开", subject: url ?? "" }
  : type === "find_in_page" ? { name: "查找", subject: pattern ?? "" }
  : undefined;

export function errorMessage(error: unknown): string {
  return error instanceof Error ? error.message : String(error);
}

export class Model {
  readonly #endpoint: string;
  readonly #name: string;
  readonly #key: string;
  readonly #deepseek: boolean;

  // The model's name as the provider knows it, e.g. deepseek-flash.
  get name() { return this.#name; }

  constructor(base = "", name = "", key = "") {
    let url: URL;
    try {
      url = new URL(base || "https://api.deepseek.com");
      if (!url.hostname || url.username || url.password || url.search || url.hash ||
          /[?#]/u.test(url.href) || (base && !/^https?:\/\//i.test(base))) {
        throw new Error();
      }
    } catch {
      throw new Error("DOU_BASE_URL must be an API base URL without credentials, query or fragment");
    }
    const host = url.hostname;
    const local = host === "localhost" || host === "127.0.0.1" || host === "[::1]";
    if (url.protocol !== "https:" && !(local && url.protocol === "http:")) {
      throw new Error("the model endpoint must use HTTPS or be on localhost");
    }
    this.#deepseek = host === "api.deepseek.com";
    this.#name = name || (this.#deepseek ? "deepseek-flash" : "");
    if (!this.#name) throw new Error("set DOU_MODEL for your model endpoint");
    if (!key && !local) throw new Error("set DOU_API_KEY or select a local model endpoint");
    this.#endpoint = url.href.replace(/\/+$/u, "") + "/chat/completions";
    this.#key = key;
  }

  // Nothing has reached the caller yet, so a rate limit, a server error or a dropped connection is safe to send again.
  async #send(signal: AbortSignal, body: string) {
    for (let attempt = 0; ; attempt++) {
      let failure: unknown;
      try {
        const response = await fetch(this.#endpoint, {
          method: "POST",
          signal,
          redirect: "manual",
          headers: {
            "Content-Type": "application/json",
            Accept: "text/event-stream",
            ...(this.#key ? { Authorization: "Bearer " + this.#key } : {}),
          },
          body,
        });
        if (![408, 429].includes(response.status) && response.status < 500) return response;
        await response.body?.cancel();
        failure = new Error("model endpoint returned HTTP " + response.status);
      } catch (error) {
        if (signal.aborted) throw error;
        failure = error;
      }
      if (attempt === retryDelays.length) throw failure;
      await pause(retryDelays[attempt]!, signal);
    }
  }

  // On DeepSeek the model also searches the web and opens pages itself, within the same request; it allows that next to the
  // program's tools only with thinking on (checked live, 2026-11-19). `searched` reports each of those steps.
  async complete(signal: AbortSignal, messages: Message[], tools: Tool[], emit: (text: string) => void = () => {}, maxTokens = 1200,
    searched: (step: Search) => void = () => {}) {
    // A deep search can take a few minutes inside one request.
    const request = AbortSignal.any([signal, AbortSignal.timeout(this.#deepseek ? 300_000 : 90_000)]);
    const response = await this.#send(request, JSON.stringify({
      model: this.#name, messages, stream: true, max_tokens: maxTokens, stream_options: { include_usage: true },
      tools: this.#deepseek ? [...tools, { type: "deepseek_web_search" }] : tools,
      ...(this.#deepseek ? { thinking: { type: "enabled" } } : {}),
    }));
    if (response.status !== 200 || !response.body) {
      // The provider says why it refused; that reason is what the user and the trace need.
      const reason = await response.text().then(text => (JSON.parse(text) as { error?: { message?: string } }).error?.message, () => undefined);
      throw new Error(`model endpoint returned HTTP ${response.status}${reason ? ": " + reason.slice(0, 300) : ""}`);
    }
    let content = "";
    let reasoning = "";
    let server: unknown[] | undefined;
    const sources: Source[] = [];
    const cited: Source[] = [];
    let finish = "";
    let usage: Record<string, unknown> | undefined;
    const calls: ToolCall[] = [];
    for await (const data of serverEvents(response.body)) {
      if (data === "[DONE]") break;
      const chunk = JSON.parse(data) as Chunk;
      if (chunk.error != null) throw new Error("model endpoint reported an error during the reply");
      usage = chunk.usage ?? usage;
      const choice = chunk.choices?.[0];
      if (!choice) continue;
      finish = choice.finish_reason || finish;
      const event = choice.server_tool_event;
      const step = event?.type === "call_started" && event.call?.action && searchStep(event.call.action);
      if (step) searched(step);
      reasoning += choice.delta?.reasoning_content ?? "";
      if (choice.delta?.server_tool_calls) {
        server = choice.delta.server_tool_calls;
        sources.push(...choice.delta.server_tool_calls.flatMap(({ calls = [] }) => calls.flatMap(call => [...call.sources ?? [], ...call.page ? [call.page] : []])));
      }
      cited.push(...(choice.delta?.annotations ?? []).flatMap(({ url_citation }) => url_citation ? [url_citation] : []));
      const text = choice.delta?.content;
      if (typeof text === "string" && text) {
        content += text;
        emit(text);
      }
      for (const delta of choice.delta?.tool_calls ?? []) {
        const index = delta.index;
        if (!Number.isInteger(index) || index < 0 || index >= 8) throw new Error("invalid tool call index");
        while (calls.length <= index) calls.push({ id: "", type: "function", function: { name: "", arguments: "" } });
        const call = calls[index]!;
        call.id = delta.id || call.id;
        call.type = delta.type || call.type;
        call.function.name += delta.function?.name ?? "";
        call.function.arguments += delta.function?.arguments ?? "";
      }
    }
    if (finish !== "stop" && finish !== "tool_calls") throw new Error(`model did not finish the reply (${finish})`);
    if ((finish === "tool_calls") !== (calls.length > 0) || calls.some(call => !call.id || !call.function.name)) {
      throw new Error("model returned an incomplete tool request");
    }
    // Each cited web page once, titled from the search result when the citation has none.
    const links = [...new Set(cited.map(({ url }) => url).filter(url => /^https?:\/\//u.test(url ?? "") && URL.canParse(url!)))].map(url => ({
      url: url!, title: [...cited, ...sources].find(source => source.url === url && source.title && source.title !== url)?.title ?? url!,
    }));
    return { content, calls, usage, reasoning, server, links };
  }
}

const pause = (ms: number, signal: AbortSignal) => new Promise<void>((resolve, reject) => {
  if (signal.aborted) return reject(signal.reason);
  const timer = setTimeout(resolve, ms);
  signal.addEventListener("abort", () => { clearTimeout(timer); reject(signal.reason); }, { once: true });
});

async function* serverEvents(stream: ReadableStream<Uint8Array>) {
  const reader = stream.getReader();
  const decoder = new TextDecoder();
  let pending = "";
  let fields: string[] = [];
  let size = 0;
  try {
    while (true) {
      const { value, done } = await reader.read();
      pending += decoder.decode(value, { stream: !done });
      if (done && pending) pending += "\n";
      let end: number;
      while ((end = pending.indexOf("\n")) >= 0) {
        const line = pending.slice(0, end).replace(/\r$/u, "");
        pending = pending.slice(end + 1);
        if (line.startsWith("data:")) {
          const data = line.slice(5).replace(/^ /u, "");
          size += data.length + 1;
          if (size > 1 << 20) throw new Error("model event is too large");
          fields.push(data);
        } else if (!line && fields.length) {
          yield fields.join("\n");
          fields = [];
          size = 0;
        }
      }
      if (pending.length > 1 << 20) throw new Error("model event is too large");
      if (done) {
        if (fields.length) yield fields.join("\n");
        return;
      }
    }
  } finally {
    await reader.cancel().catch(() => {});
    reader.releaseLock();
  }
}
