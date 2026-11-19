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
};

export type Tool = {
  type: "function";
  function: { name: string; description: string; parameters: object };
};

type Chunk = {
  error?: unknown;
  usage?: Record<string, unknown> | null;
  choices?: {
    finish_reason?: string | null;
    delta?: {
      content?: string;
      tool_calls?: (Partial<Omit<ToolCall, "function">> & {
        index: number;
        function?: Partial<ToolCall["function"]>;
      })[];
    };
  }[];
};

const retryDelays = [1_000, 2_000, 4_000];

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

  async complete(signal: AbortSignal, messages: Message[], tools: Tool[], emit: (text: string) => void = () => {}, maxTokens = 1200) {
    const request = AbortSignal.any([signal, AbortSignal.timeout(90_000)]);
    const response = await this.#send(request, JSON.stringify({
      model: this.#name, messages, tools, stream: true, max_tokens: maxTokens, stream_options: { include_usage: true },
      ...(this.#deepseek ? { thinking: { type: "disabled" } } : {}),
    }));
    if (response.status !== 200 || !response.body) {
      await response.body?.cancel();
      throw new Error("model endpoint returned HTTP " + response.status);
    }
    let content = "";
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
    return { content, calls, usage };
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
