import * as lark from "@larksuiteoapi/node-sdk";
import { Readable } from "node:stream";
import type { Quote } from "./memory.ts";

// Longer replies are cut by the program rather than split by the model; Feishu takes a post of up to 30 KB.
const maxReply = 6000;
// A literal text is never cut: it goes in parts of this many characters, each at most 7 bytes after both layers of JSON.
const literalPart = 4000;
const rateLimited = 99991400;

// A message's text, images and file attachments; `unread` says why an attachment or the message itself could not be taken.
// `recalled` is the message it replies to as Dou keeps it, with its stored pictures; `quote` is one Dou keeps nothing of, as
// Feishu returns it: who sent that, its text and how many images it had (they lead `images`).
// `owner` is set when the first listed user, Max, said it.
export type Attachment = { name: string; data: Buffer; source: { message: string; at?: number; quoted?: true } };
export type Recalled = { quote: Quote; images: string[] };
export type Message = { id: string; text: string; images: Buffer[]; files?: Attachment[]; recalled?: Recalled; quote?: Quote; unread?: string; said?: number; offline?: boolean; owner?: boolean };

type Element = { tag?: string; text?: string; image_key?: string };
type FileRef = { key: string; name: string };

// What a message holds: an image message is one image; a file message is one file; a post is lines of text and images.
function parts(type: string, content: string): { text: string; keys: string[]; files: FileRef[] } {
  const parsed = JSON.parse(content) as { text?: string; image_key?: string; file_key?: string; file_name?: string; content?: Element[][] };
  if (type === "text") return { text: String(parsed.text ?? ""), keys: [], files: [] };
  if (type === "image") return { text: "", keys: parsed.image_key ? [parsed.image_key] : [], files: [] };
  if (type === "file") {
    return {
      text: "",
      keys: [],
      files: parsed.file_key ? [{ key: parsed.file_key, name: String(parsed.file_name || "file") }] : [],
    };
  }
  if (type === "post") {
    const lines = parsed.content ?? [];
    return {
      // Dou's own replies are posts of one md element; a quoted one comes back that way.
      text: lines.map(line => line.map(element => ["text", "a", "md"].includes(element.tag ?? "") ? element.text ?? "" : "").join("")).join("\n").trim(),
      keys: lines.flat().flatMap(element => element.tag === "img" && element.image_key ? [element.image_key] : []),
      files: [],
    };
  }
  throw new Error("这种消息 Dou 还看不懂，现在能看文字、图片、图文和文件消息。");
}

const maxImage = 32 << 20;
// How much of a quoted message the agent is shown.
export const maxQuote = 2000;
// As many images as the agent takes in one message; a post with more is refused before anything is downloaded.
const maxImages = 9;
const maxFiles = 4;
const downloadTime = 60_000;

// A refused download's body is a stream too; Feishu's code and message are in it (a missing im:resource permission, say).
async function refusal(error: unknown) {
  const data = (error as { response?: { data?: unknown } }).response?.data;
  if (data instanceof Readable) {
    try {
      let text = "";
      for await (const chunk of data) if ((text += chunk).length > 4096) break;
      const { code, msg } = JSON.parse(text) as { code?: number; msg?: string };
      if (msg) return `${code}: ${msg}`;
    } catch {}
  }
  return reason(error);
}

const reason = (error: unknown) => {
  const response = (error as { response?: { status?: number; data?: { code?: number; msg?: string } } }).response;
  return response?.data?.msg ? `${response.data.code}: ${response.data.msg}` : (error as Error).message;
};

// The SDK logs a failed request whole, and a token request's body holds the app secret: only the reason reaches the log.
const log = (level: string) => (parts: unknown[]) =>
  console.error(`[${level}]:`, ...parts.map(part => part instanceof Error ? reason(part) : part));
const logger: lark.Logger = { error: log("error"), warn: log("warn"), info: log("info"), debug: log("debug"), trace: log("trace") };

// No answer from Feishu at all: a network error rather than a refusal.
const unreachable = (error: unknown) => {
  const { code, cause, response } = error as { code?: string; cause?: { code?: string }; response?: { status?: number } };
  return !response && /^(E[A-Z]+|ERR_NETWORK)$/u.test(code ?? cause?.code ?? "") || (response?.status ?? 0) >= 500;
};

// Feishu as a second entrance, reached over its long connection so the Mac mini needs no public address. Only messages
// from the listed users in a one-to-one chat with the bot come in; everything else is dropped.
export class Feishu {
  readonly #client: lark.Client;
  readonly #socket: lark.WSClient;
  // Who receives what Dou starts itself, such as a scheduled reminder: the first listed user.
  readonly #user: string;
  readonly #reactions = new Map<string, Promise<string | undefined>>();

  private constructor(client: lark.Client, socket: lark.WSClient, user: string) {
    this.#client = client;
    this.#socket = socket;
    this.#user = user;
  }

  // Off unless DOU_FEISHU_APP_ID is set. A configuration Feishu rejects turns the entrance off instead of running it
  // half-configured. Rejects when Feishu could not be reached at all (no network yet at login, say), so the caller tries again.
  // `last` is the last message Dou took, where reading the chat starts after a time offline. `recall` finds a quoted message
  // among what Dou keeps, by its Feishu ID.
  static async open(receive: (message: Message) => Promise<void>, last: () => string | undefined, recall: (id: string) => Recalled | undefined) {
    const { DOU_FEISHU_APP_ID: appId, DOU_FEISHU_APP_SECRET: appSecret = "", DOU_FEISHU_USERS: users = "" } = process.env;
    if (!appId) return;
    try {
      const allowed = new Set(users.split(",").map(user => user.trim()).filter(Boolean));
      const owner = [...allowed][0] ?? "";
      const client = new lark.Client({ appId, appSecret, logger, loggerLevel: lark.LoggerLevel.warn });
      const { code, msg, bot } = await client.request<{ code: number; msg: string; bot?: { app_name: string } }>(
        { method: "GET", url: "/open-apis/bot/v3/info" });
      if (code !== 0 || !bot) throw new Error(`${code}: ${msg}`);
      // Feishu delivers an event again when it saw no acknowledgement in time; a repeat must not become a second task.
      const seen = new Set<string>();
      // Images are downloaded before their message is handed on, one message after another, so a picture and the question
      // sent after it arrive in that order. Feishu takes the event as received only when its handler resolves, here once the
      // message is a saved task: a restart before that gets it delivered again.
      let queue = Promise.resolve();
      const download = async (message: string, key: string, kind: "image" | "file", signal: AbortSignal) => {
        const label = kind === "file" ? "文件" : "图片";
        const resource = await client.im.v1.messageResource.get({ path: { message_id: message, file_key: key }, params: { type: kind } })
          .catch(async error => {
            console.error(`Dou could not download a Feishu ${kind}:`, await refusal(error));
            throw new Error(`${label}没取到，再发一次试试`);
          });
        const stream = resource.getReadableStream();
        signal.addEventListener("abort", () => stream.destroy(), { once: true });
        const chunks: Buffer[] = [];
        let size = 0;
        for await (const chunk of stream) {
          size += chunk.length;
          if (size > maxImage) throw new Error(`${label}太大了，换${kind === "file" ? "一个" : "一张"} 30 MB 以内的`);
          chunks.push(chunk);
        }
        return Buffer.concat(chunks);
      };
      // A download that stalls without failing must not hold every later message.
      // The message a reply quotes, as words for the agent and its images/files: without it, "我问这个" means nothing.
      const quoted = async (id: string) => {
        const { data } = await client.im.v1.message.get({ path: { message_id: id } })
          .catch(error => {
            console.error("Dou could not read a quoted Feishu message:", reason(error));
            throw new Error("引用的消息暂时读不到");
          });
        const item = data?.items?.[0];
        if (!item?.body?.content || !item.msg_type) throw new Error("引用的消息已经不在了");
        const { text, keys, files } = parts(item.msg_type, item.body.content);
        const from = item.sender?.sender_type === "app" ? "dou" as const : "user" as const;
        const summary = text || (files.length ? files.map(f => `[文件] ${f.name}`).join("、") : "");
        const at = Number(item.create_time);
        return { quote: { from, text: summary.length > maxQuote ? summary.slice(0, maxQuote) + "…" : summary, images: keys.length,
          ...at > 0 ? { at } : {} }, keys, files, id, at };
      };
      const within = <T>(work: Promise<T>, signal: AbortSignal) => Promise.race([work, new Promise<never>((_, reject) =>
        signal.addEventListener("abort", () => reject(new Error("附件下载超时了，再发一次试试")), { once: true }))]);
      // A message from an allowed user in the one-to-one chat, pushed by Feishu or read from the chat after a time offline.
      const take = (id: string, type: string, content: string, sender: string, at: number, parent?: string, offline = false) => {
        if (seen.has(id)) return;
        seen.add(id);
        if (seen.size > 1000) seen.delete(seen.values().next().value!);
        return queue = queue.then(async () => {
          let taken: Message;
          try {
            const own = parts(type, content);
            const recalled = parent ? recall(parent) : undefined;
            const quote = parent && !recalled ? await quoted(parent) : undefined;
            const imageSources = [...(quote?.keys.map(key => [quote.id, key] as const) ?? []), ...own.keys.map(key => [id, key] as const)];
            const fileSources = [...(quote?.files.map(file => ({ file, message: quote.id, time: quote.at, quoted: true as const })) ?? []),
              ...own.files.map(file => ({ file, message: id, time: at, quoted: undefined }))];
            if (imageSources.length > maxImages) throw new Error(`一次最多看 ${maxImages} 张图`);
            if (fileSources.length > maxFiles) throw new Error(`一次最多发 ${maxFiles} 个文件`);
            const signal = AbortSignal.timeout(downloadTime);
            const [images, files] = await within(Promise.all([
              Promise.all(imageSources.map(([from, key]) => download(from, key, "image", signal))),
              Promise.all(fileSources.map(async ({ file, message, time, quoted }) => ({
                name: file.name, data: await download(message, file.key, "file", signal),
                source: { message, ...Number.isFinite(time) && time > 0 ? { at: time } : {}, ...quoted ? { quoted } : {} },
              }))),
            ]), signal);
            taken = { id, text: own.text, images, ...files.length ? { files } : {}, ...recalled ? { recalled } : quote ? { quote: quote.quote } : {} };
          } catch (error) {
            taken = { id, text: "", images: [], unread: reason(error) };
          }
          if (Number.isFinite(at) && at > 0) {
            taken.said = at;
            if (offline) taken.offline = true;
          }
          if (sender === owner) taken.owner = true;
          await receive(taken);
        }).catch(error => console.error("Dou could not take a Feishu message:", reason(error)));
      };
      const dispatcher = new lark.EventDispatcher({}).register({
        "im.message.receive_v1": ({ sender, message }) => {
          if (message.chat_type !== "p2p" || sender.sender_type !== "user") return;
          const user = sender.sender_id?.open_id ?? "";
          if (!allowed.has(user)) return console.error(`Dou on Feishu ignored a message from ${user}, who is not in DOU_FEISHU_USERS.`);
          return take(message.message_id, message.message_type, message.content, user, Number(message.create_time), message.parent_id);
        },
      });
      // Feishu does not keep what was said while the socket was down (11-28/29: two photos said to an offline Dou were never
      // seen), so after each connection the chat is read from the last message Dou took.
      const catchUp = async () => {
        const from = last();
        if (!from) return;
        try {
          const { data } = await client.im.v1.message.get({ path: { message_id: from } });
          const { chat_id, create_time } = data?.items?.[0] ?? {};
          if (!chat_id) return;
          let after = false;
          for await (const page of await client.im.v1.message.listWithIterator({ params: { container_id_type: "chat",
            container_id: chat_id, start_time: String(Math.floor(Number(create_time) / 1000)), sort_type: "ByCreateTimeAsc", page_size: 50 } })) {
            for (const item of page?.items ?? []) {
              const { message_id: id, msg_type: type, body, sender, deleted, parent_id, create_time: time } = item;
              if (after && id && type && body && !deleted && sender?.sender_type === "user" && allowed.has(sender.id)) {
                void take(id, type, body.content, sender.id, Number(time), parent_id, true);
              }
              after ||= id === from;
            }
          }
        } catch (error) {
          console.error("Dou could not read what was said on Feishu while it was away:", reason(error));
        }
      };
      const socket = new lark.WSClient({ appId, appSecret, logger, loggerLevel: lark.LoggerLevel.warn, handshakeTimeoutMs: 15_000,
        onReconnected: () => void catchUp() });
      await socket.start({ eventDispatcher: dispatcher });
      void catchUp();
      console.error(`Dou is on Feishu as ${bot.app_name}.`);
      return new Feishu(client, socket, owner);
    } catch (error) {
      if (unreachable(error)) throw new Error(reason(error));
      console.error("Dou's Feishu entrance is off:", reason(error));
    }
  }

  // Answers a message. `key` makes a resend after an unknown outcome arrive once. Resolves once Feishu has taken the reply, with
  // the IDs of the messages it became, or with Feishu's reason when it refused it for good (the message is gone, say); rejects
  // when it may succeed later. A literal text, such as an email to approve, is sent whole as plain text rather than Markdown.
  reply(to: string, text: string, key: string, literal = false) {
    return this.#post(text, key, literal, to);
  }

  // Starts a message to the user, under the same rules as a reply.
  send(text: string, key: string, literal = false) {
    return this.#post(text, key, literal);
  }

  async #post(text: string, key: string, literal: boolean, to?: string) {
    const characters = Array.from(text);
    const parts = literal
      ? Array.from({ length: Math.ceil(characters.length / literalPart) || 1 }, (_, i) => characters.slice(i * literalPart, (i + 1) * literalPart).join(""))
      : [text.length > maxReply ? text.slice(0, maxReply) + "\n\n（后面太长，飞书里发不下，全文见 Dou app。）" : text];
    let refused: string | undefined;
    const sent: string[] = [];
    try {
      for (const [index, part] of parts.entries()) {
        const data = { msg_type: "post", uuid: index ? `${key}-${index}` : key, content: JSON.stringify({ zh_cn: { content: [[{ tag: literal ? "text" : "md", text: part }]] } }) };
        const { code, msg, data: message } = to
          ? await this.#client.im.v1.message.reply({ path: { message_id: to }, data })
          : await this.#client.im.v1.message.create({ params: { receive_id_type: "open_id" }, data: { ...data, receive_id: this.#user } });
        if (code) {
          refused = `${code}: ${msg}`;
          break;
        }
        if (message?.message_id) sent.push(message.message_id);
      }
    } catch (error) {
      const { status = 0, data } = (error as { response?: { status?: number; data?: { code?: number } } }).response ?? {};
      if (status < 400 || status >= 500 || status === 429 || data?.code === rateLimited) throw new Error(reason(error));
      refused = reason(error);
    }
    if (refused) console.error("Feishu refused Dou's reply:", refused);
    return { refused, sent };
  }

  // Marks a message as being worked on, so the user sees it arrived; `done` takes the mark off once it is answered. A
  // restart forgets the mark, which then stays.
  react(to: string) {
    this.#reactions.set(to, this.#client.im.v1.messageReaction
      .create({ path: { message_id: to }, data: { reaction_type: { emoji_type: "Typing" } } })
      .then(({ data }) => data?.reaction_id, error => void console.error("Dou could not react on Feishu:", reason(error))));
  }

  done(to: string) {
    const reaction = this.#reactions.get(to);
    this.#reactions.delete(to);
    void reaction?.then(id => id && this.#client.im.v1.messageReaction.delete({ path: { message_id: to, reaction_id: id } }))
      .catch(error => console.error("Dou could not clear its reaction on Feishu:", reason(error)));
  }

  close() {
    this.#socket.close({ force: true });
  }
}
