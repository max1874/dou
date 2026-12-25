import { errorMessage, Failure } from "./types.ts";
import type { Link, Message, Step, Tool, ToolCall } from "./types.ts";
import { bestReadHere, readPage } from "./web.ts";
import type { Page } from "./web.ts";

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

// Every error thrown here is what Max reads when a task fails: what happened in his words, and what to do only when sending
// it again would not help (再试一次 sits beside it); the technical reason goes to the log.
const failed = (what: string, detail: string, advice?: string) => {
  console.error("model endpoint:", detail.slice(0, 300));
  return new Failure(what, advice);
};
const busy = "模型服务一直很忙";
const cut = "模型的连接断了";
const garbled = "模型服务回的内容乱了";

const searchStep = ({ type, queries, url, pattern }: Action): Step | undefined =>
  type === "search" ? { name: "搜索", subject: (queries ?? []).join(" / ") }
  : type === "open_page" || type === "read_link" ? { name: "打开", subject: url ?? "" }
  : type === "find_in_page" ? { name: "查找", subject: pattern ?? "" }
  : undefined;

export class Model {
  readonly #baseUrl: string;
  readonly #endpoint: string;
  readonly #name: string;
  readonly #key: string;
  readonly #deepseek: boolean;

  // The model's name as the provider knows it, e.g. deepseek-flash.
  get name() { return this.#name; }
  // DeepSeek's standalone Search & Fetch APIs (/v1/tools/search, /v1/tools/fetch) keep tool execution inside dou-sdk's
  // own loop instead of handing control to the chatbot server tool `deepseek_web_search` (which hijacked step 1 and
  // dropped workspace tools on 4/4 turns on 2026-12-16; DeepSeek's Web Tools docs explicitly reserve it for chatbots).
  get webToolsEnabled() { return this.#deepseek && Boolean(this.#key); }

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
    this.#baseUrl = url.href.replace(/\/+$/u, "");
    this.#endpoint = this.#baseUrl + "/chat/completions";
    this.#key = key;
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
      try {
        const response = await fetch(this.#endpoint, {
          method: "POST",
          signal: request,
          redirect: "manual",
          headers: {
            "Content-Type": "application/json",
            Accept: "text/event-stream",
            ...(this.#key ? { Authorization: "Bearer " + this.#key } : {}),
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

  async #toolRequest(signal: AbortSignal, path: string, payload: Record<string, unknown>, timeoutMs: number): Promise<Record<string, unknown>> {
    let attempts = 0;
    for (;;) {
      const request = AbortSignal.any([signal, AbortSignal.timeout(timeoutMs)]);
      const response = await fetch(`${this.#baseUrl}${path}`, {
        method: "POST",
        signal: request,
        redirect: "manual",
        headers: {
          "Content-Type": "application/json",
          Authorization: "Bearer " + this.#key,
        },
        body: JSON.stringify(payload),
      });
      if ([408, 429].includes(response.status) || response.status >= 500) {
        await response.body?.cancel();
        if (attempts >= retryDelays.length) throw new Error(`web tool failed (${response.status})`);
        await pause(retryDelays[attempts++]!, signal);
        continue;
      }
      const text = await response.text().catch(() => "");
      let json: Record<string, unknown> = {};
      try { json = JSON.parse(text) as Record<string, unknown>; } catch {}
      if (response.status !== 200) {
        const msg = (json.error as { message?: string } | undefined)?.message || text.slice(0, 200) || `HTTP ${response.status}`;
        throw new Error(`web tool error (${response.status}): ${msg}`);
      }
      return json;
    }
  }

  /** DeepSeek Search API (`POST /v1/tools/search`): returns compact, context-bounded search results. */
  async search(signal: AbortSignal, query: string, count = 5, oriQuestion?: string): Promise<{
    results: { title: string; url: string; site_name?: string; date?: string; summary: string }[];
  }> {
    const clamped = Math.min(Math.max(Math.trunc(count) || 5, 1), 10);
    const body: Record<string, unknown> = { query, count: clamped, need_content: false };
    if (oriQuestion?.trim()) body.ori_question = oriQuestion.trim().slice(0, 128);
    const data = await this.#toolRequest(signal, "/v1/tools/search", body, 20_000);
    const raw = Array.isArray(data.results) ? data.results as Record<string, unknown>[] : [];
    const results = raw.slice(0, clamped).map(item => {
      const summary = String(item.summary || item.snippet || "").trim();
      return {
        title: String(item.title || ""),
        url: String(item.url || ""),
        ...(typeof item.site_name === "string" && item.site_name ? { site_name: item.site_name } : {}),
        ...(typeof item.date === "string" && item.date ? { date: item.date.slice(0, 10) } : {}),
        summary: summary.length > 480 ? summary.slice(0, 480) + "…" : summary,
      };
    }).filter(item => item.url);
    return { results };
  }

  /** One URL as bounded text, from DeepSeek's Fetch API (`POST /v1/tools/fetch`) or this computer itself, whichever can: DeepSeek
   * could not open 15 of 48 pages from 2026-12-08 to 12-22. */
  async fetchPage(signal: AbortSignal, url: string): Promise<Page & { url: string; truncated?: boolean }> {
    const there = (): Promise<Page> => this.#fetched(signal, url);
    const here = () => readPage(signal, url);
    const [first, second] = bestReadHere(url) ? [here, there] : [there, here];
    const { title, content: full, pictures } = await first().catch((error: unknown) => {
      signal.throwIfAborted();
      return second().catch((other: unknown) => {
        signal.throwIfAborted();
        throw new Error(`${errorMessage(other)} (before that, ${errorMessage(error)})`);
      });
    });
    const cap = 12_000;
    const truncated = full.length > cap;
    return {
      title,
      url,
      content: truncated ? full.slice(0, cap) + `\n…（网页正文过长，已截断 ${full.length - cap} 字）` : full,
      ...(truncated ? { truncated: true } : {}),
      ...(pictures?.length ? { pictures } : {}),
    };
  }

  async #fetched(signal: AbortSignal, url: string) {
    const data = await this.#toolRequest(signal, "/v1/tools/fetch", { url }, 30_000);
    const title = typeof data.title === "string" ? data.title.trim() : "";
    const content = typeof data.content === "string" ? data.content.trim() : "";
    if (!content) throw new Error("web tool returned no text");
    return { title, content };
  }

  async complete(signal: AbortSignal, messages: Message[], tools: Tool[], emit: (text: string) => void = () => {}, maxTokens = 1200,
    searched: (step: Step) => void = () => {}, waiting: (reason?: string) => void = () => {}) {
    const { response, request } = await this.#send(signal, this.#deepseek ? 180_000 : 90_000, JSON.stringify({
      model: this.#name, messages, stream: true, max_tokens: maxTokens, stream_options: { include_usage: true },
      ...(tools.length ? { tools } : {}),
      ...(this.#deepseek ? { thinking: { type: "enabled" } } : {}),
    }), waiting);
    if (response.status !== 200 || !response.body) {
      // Some providers echo the rejected credential in an authentication error.
      const status = response.status;
      if (status === 401 || status === 403) {
        await response.body?.cancel();
        throw failed("模型服务不认 Dou 的密钥", `refused (${status})`, "要换一个密钥。");
      }
      const text = await response.text().catch(() => "");
      let reason: string | undefined;
      try { reason = (JSON.parse(text) as { error?: { message?: string } }).error?.message; } catch { reason = text.slice(0, 200); }
      const detail = `refused (${status}): ${reason ?? ""}`;
      throw status === 402 ? failed("模型服务的余额用完了", detail, "充值后再试。")
        : status === 429 || status >= 500 ? failed(busy, detail)
        : failed("模型服务不接受这次请求", detail, "原样再试也一样，换个说法试试。");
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
        if (!Number.isInteger(index) || index < 0 || index >= 64) throw failed(garbled, `invalid tool call index ${index}`);
        while (calls.length <= index) calls.push({ id: "", type: "function", function: { name: "", arguments: "" } });
        const call = calls[index]!;
        call.id = delta.id || call.id;
        call.type = delta.type || call.type;
        call.function.name += delta.function?.name ?? "";
        call.function.arguments += delta.function?.arguments ?? "";
      }
    }
    if (finish !== "stop" && finish !== "tool_calls") {
      const detail = `did not finish the reply (${finish || "no finish reason"})`;
      throw finish === "length" ? failed("说得太长，被模型截住了", detail, "可以让 Dou 说简短些。")
        : finish === "content_filter" ? failed("模型服务拦下了这次回复", detail, "换个说法试试。")
        : failed(cut, detail);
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
