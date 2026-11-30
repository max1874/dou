import type { Link, Message, Step, Tool, ToolCall } from "./types.ts";

type Action = { type?: string; queries?: string[]; url?: string; pattern?: string };
type Source = { url?: string; title?: string | null };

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
// How often a request that cannot reach the model service at all tries again once those are spent.
const offlineDelay = 10_000;

// The message of every error thrown here is what Max reads when a task fails, so it says in his words what happened and
// whether trying again helps; the technical reason goes to the log.
const failed = (said: string, detail: string) => {
  console.error("model endpoint:", detail.slice(0, 300));
  return new Error(said);
};
const busy = "模型服务一直很忙，过会儿再试";
const cut = "回复中途断了，可以再试一次";
const garbled = "模型服务回的内容乱了，可以再试一次";

const searchStep = ({ type, queries, url, pattern }: Action): Step | undefined =>
  type === "search" ? { name: "搜索", subject: (queries ?? []).join(" / ") }
  : type === "open_page" || type === "read_link" ? { name: "打开", subject: url ?? "" }
  : type === "find_in_page" ? { name: "查找", subject: pattern ?? "" }
  : undefined;

export class Model {
  readonly #endpoint: string;
  readonly #name: string;
  readonly #key: () => string;
  readonly #local: boolean;
  readonly #deepseek: boolean;
  // The provider's own web search exists only on deepseek-flash: deepseek-v4-pro refuses every request that carries it (2026-11-26).
  readonly #searches: boolean;

  // The model's name as the provider knows it, e.g. deepseek-flash.
  get name() { return this.#name; }

  constructor(base = "", name = "", key: string | (() => string) = "") {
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
    this.#local = host === "localhost" || host === "127.0.0.1" || host === "[::1]";
    if (url.protocol !== "https:" && !(this.#local && url.protocol === "http:")) {
      throw new Error("the model endpoint must use HTTPS or be on localhost");
    }
    this.#deepseek = host === "api.deepseek.com";
    this.#name = name || (this.#deepseek ? "deepseek-flash" : "");
    this.#searches = this.#deepseek && this.#name === "deepseek-flash";
    if (!this.#name) throw new Error("set DOU_MODEL for your model endpoint");
    this.#key = typeof key === "function" ? key : () => key;
    if (typeof key === "string" && !key && !this.#local) throw new Error("set DOU_API_KEY or select a local model endpoint");
    this.#endpoint = url.href.replace(/\/+$/u, "") + "/chat/completions";
  }

  // Nothing has reached the caller yet, so a rate limit, a server error or a dropped connection is safe to send again. A
  // connection that cannot open means the network or the proxy is down, and then no task can do anything: the request waits
  // for it to return, however long, instead of failing a message Max would have to say again (2026-11-24: the primary Mac had
  // no DNS for 4.5 hours and every message in that time was lost). `waiting` says so in his words, and says when it is over.
  async #send(signal: AbortSignal, limit: number, body: string, waiting: (reason?: string) => void) {
    let refused = 0;
    let unreachable = 0;
    for (;;) {
      const request = AbortSignal.any([signal, AbortSignal.timeout(limit)]);
      let failure: unknown;
      const key = this.#key();
      if (!key && !this.#local) throw new Error("Dou 读不到模型密钥，请在主 Mac 的设置里重新填写。");
      try {
        const response = await fetch(this.#endpoint, {
          method: "POST",
          signal: request,
          redirect: "manual",
          headers: {
            "Content-Type": "application/json",
            Accept: "text/event-stream",
            ...(key ? { Authorization: "Bearer " + key } : {}),
          },
          body,
        });
        if (unreachable > retryDelays.length) waiting();
        unreachable = 0;
        if (![408, 429].includes(response.status) && response.status < 500) return { response, request };
        await response.body?.cancel();
        failure = `answered ${response.status}`;
      } catch (error) {
        if (request.aborted) throw error;
        failure = error;
      }
      // fetch reports a connection that never opened as a bare TypeError("fetch failed"), with the reason in its cause.
      if (failure instanceof TypeError && failure.cause) {
        if (unreachable === retryDelays.length) {
          console.error("model endpoint: unreachable, waiting for it:", `${failure.message} ${String(failure.cause)}`.slice(0, 300));
          waiting(`连不上模型服务 ${new URL(this.#endpoint).host}，主 Mac 的网络或代理可能断了。通了就接着做，不用重发`);
        }
        await pause(retryDelays[unreachable++] ?? offlineDelay, signal);
      } else {
        if (refused === retryDelays.length) throw failed(busy, String(failure));
        await pause(retryDelays[refused++]!, signal);
      }
    }
  }

  // On DeepSeek the model also searches the web and opens pages itself, within the same request; it allows that next to the
  // program's tools only with thinking on (checked live, 2026-11-19). `searched` reports each of those steps.
  async complete(signal: AbortSignal, messages: Message[], tools: Tool[], emit: (text: string) => void = () => {}, maxTokens = 1200,
    searched: (step: Step) => void = () => {}, waiting: (reason?: string) => void = () => {}) {
    // A deep search can take a few minutes inside one request; the limit runs from each try, not across a wait for the network.
    const { response, request } = await this.#send(signal, this.#deepseek ? 300_000 : 90_000, JSON.stringify({
      model: this.#name, messages, stream: true, max_tokens: maxTokens, stream_options: { include_usage: true },
      tools: this.#searches ? [...tools, { type: "deepseek_web_search" }] : tools,
      ...(this.#deepseek ? { thinking: { type: "enabled" } } : {}),
    }), waiting);
    if (response.status !== 200 || !response.body) {
      // Some providers echo the rejected credential in an authentication error.
      const status = response.status;
      if (status === 401 || status === 403) {
        await response.body?.cancel();
        throw failed("模型服务不认 Dou 的密钥，要在主 Mac 上换一个", `refused (${status})`);
      }
      const text = await response.text().catch(() => "");
      let reason: string | undefined;
      try { reason = (JSON.parse(text) as { error?: { message?: string } }).error?.message; } catch { reason = text.slice(0, 200); }
      throw failed(status === 402 ? "模型服务的余额用完了，充值后再试"
        : status === 429 || status >= 500 ? busy
        : "模型服务不接受这次请求，原样再试也一样，换个说法试试", `refused (${status}): ${reason ?? ""}`);
    }
    let content = "";
    let reasoning = "";
    let server: unknown[] | undefined;
    const sources: Source[] = [];
    const cited: Source[] = [];
    let finish = "";
    let usage: Record<string, unknown> | undefined;
    const calls: ToolCall[] = [];
    for await (const data of serverEvents(response.body, request)) {
      if (data === "[DONE]") break;
      let chunk: Chunk;
      try {
        chunk = JSON.parse(data) as Chunk;
      } catch {
        throw failed(garbled, `unreadable event: ${data}`);
      }
      if (chunk.error != null) throw failed(cut, `error during the reply: ${JSON.stringify(chunk.error)}`);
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
        if (!Number.isInteger(index) || index < 0 || index >= 8) throw failed(garbled, `invalid tool call index ${index}`);
        while (calls.length <= index) calls.push({ id: "", type: "function", function: { name: "", arguments: "" } });
        const call = calls[index]!;
        call.id = delta.id || call.id;
        call.type = delta.type || call.type;
        call.function.name += delta.function?.name ?? "";
        call.function.arguments += delta.function?.arguments ?? "";
      }
    }
    if (finish !== "stop" && finish !== "tool_calls") {
      throw failed(finish === "length" ? "回复太长，说到一半被截住了，可以让 Dou 说简短些"
        : finish === "content_filter" ? "模型服务拦下了这次回复，换个说法试试"
        : cut, `did not finish the reply (${finish || "no finish reason"})`);
    }
    if ((finish === "tool_calls") !== (calls.length > 0) || calls.some(call => !call.id || !call.function.name)) {
      throw failed(garbled, "incomplete tool request");
    }
    // Each cited web page once, titled from the search result when the citation has none.
    const links: Link[] = [...new Set(cited.map(({ url }) => url).filter(url => /^https?:\/\//u.test(url ?? "") && URL.canParse(url!)))].map(url => ({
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

async function* serverEvents(stream: ReadableStream<Uint8Array>, signal: AbortSignal) {
  const reader = stream.getReader();
  const decoder = new TextDecoder();
  let pending = "";
  let fields: string[] = [];
  let size = 0;
  try {
    while (true) {
      // A stop or timeout keeps its own error; a connection dropped mid-reply is said in Max's words.
      const { value, done } = await reader.read().catch(error => {
        throw signal.aborted ? error : failed(cut, `stream broke: ${String(error?.cause ?? error)}`);
      });
      pending += decoder.decode(value, { stream: !done });
      if (done && pending) pending += "\n";
      let end: number;
      while ((end = pending.indexOf("\n")) >= 0) {
        const line = pending.slice(0, end).replace(/\r$/u, "");
        pending = pending.slice(end + 1);
        if (line.startsWith("data:")) {
          const data = line.slice(5).replace(/^ /u, "");
          size += data.length + 1;
          if (size > 1 << 20) throw failed(garbled, "event is too large");
          fields.push(data);
        } else if (!line && fields.length) {
          yield fields.join("\n");
          fields = [];
          size = 0;
        }
      }
      if (pending.length > 1 << 20) throw failed(garbled, "event is too large");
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
