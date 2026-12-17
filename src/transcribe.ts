import { randomUUID } from "node:crypto";
import { existsSync, readFileSync } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";

export type TranscribeConfig = {
  apiKey?: string;
  resourceId?: string;
  lexiconDir?: string;
};

// Doubao Streaming ASR 2.0, one-sentence mode: the whole clip goes up, one final result comes back.
const endpoint = "wss://openspeech.bytedance.com/api/v3/sauc/bigmodel_nostream";
const defaultResource = "volc.seedasr.sauc.duration";
const maxAudioBytes = 8 << 20;
const packetBytes = 6_400; // 200 ms of 16 kHz 16-bit mono, the packet size the service recommends

/** `wrong<TAB>right` lines of `terms.txt` in the lexicon (`~/Projects/Repo/asr-lexicon` by default). */
function loadRules(dir: string): [string, string][] {
  const file = join(dir, "terms.txt");
  if (!existsSync(file)) return [];
  return readFileSync(file, "utf8").split(/\r?\n/u)
    .filter(line => !line.trimStart().startsWith("#"))
    .map(line => line.split("\t") as [string, string])
    .filter(([wrong, right]) => wrong && right && !right.startsWith("#"));
}

/** The sample rate and pcm_s16le samples of a mono 16-bit WAV, the only audio the service takes uncompressed. */
function wavSamples(wav: Buffer): { rate: number; pcm: Buffer } {
  if (wav.toString("ascii", 0, 4) !== "RIFF" || wav.toString("ascii", 8, 12) !== "WAVE") throw new Error("这段录音的格式不对，请更新 iPhone 上的 Dou。");
  let rate = 0;
  for (let at = 12; at + 8 <= wav.length;) {
    const id = wav.toString("ascii", at, at + 4);
    const size = wav.readUInt32LE(at + 4);
    if (id === "fmt ") {
      if (wav.readUInt16LE(at + 8) !== 1 || wav.readUInt16LE(at + 10) !== 1 || wav.readUInt16LE(at + 22) !== 16) break;
      rate = wav.readUInt32LE(at + 12);
    } else if (id === "data" && rate) {
      return { rate, pcm: wav.subarray(at + 8, Math.min(wav.length, at + 8 + size)) };
    }
    at += 8 + size + (size & 1);
  }
  throw new Error("这段录音的格式不对，请更新 iPhone 上的 Dou。");
}

// Frames: a 4-byte header (version 1, header size 1, type, flags, serialization, compression), a big-endian size, the payload.
const frame = (type: number, flags: number, json: boolean, payload: Buffer) => {
  const size = Buffer.alloc(4);
  size.writeUInt32BE(payload.length);
  return Buffer.concat([Buffer.from([0x11, type << 4 | flags, json ? 0x10 : 0x00, 0x00]), size, payload]);
};

/** A server frame: its text so far and whether it is the last, or the service's error. */
function readFrame(data: Buffer): { text?: string; last: boolean } {
  const type = data[1]! >> 4, flags = data[1]! & 0x0f;
  let at = (data[0]! & 0x0f) * 4;
  if (type === 0b1111) {
    const message = data.toString("utf8", at + 8, at + 8 + data.readUInt32BE(at + 4));
    console.error(`Dou transcribe failed (${data.readUInt32BE(at)}): ${message}`);
    throw new Error("语音识别暂时失败了，再试一次。");
  }
  if (flags & 0b0001) at += 4;
  const payload = data.subarray(at + 4, at + 4 + data.readUInt32BE(at));
  const text = payload.length ? (JSON.parse(payload.toString("utf8")) as { result?: { text?: string } }).result?.text : undefined;
  return { text, last: (flags & 0b0010) !== 0 };
}

/** Speech-to-text of one recorded WAV clip through Doubao, then the lexicon's replacement rules. */
export async function transcribeAudio(audio: Buffer, config: TranscribeConfig = {}): Promise<{ text: string }> {
  const apiKey = (config.apiKey ?? process.env.DOU_ASR_API_KEY ?? "").trim();
  if (!apiKey) throw new Error("主 Mac 还没配置语音转写密钥（DOU_ASR_API_KEY）。");
  if (!audio.length) throw new Error("这段录音是空的。");
  if (audio.length > maxAudioBytes) throw new Error("这段录音太长了，分两次说吧。");
  const { rate, pcm } = wavSamples(audio);

  const socket = new WebSocket(endpoint, {
    headers: {
      "X-Api-Key": apiKey,
      "X-Api-Resource-Id": config.resourceId ?? process.env.DOU_ASR_RESOURCE_ID ?? defaultResource,
      "X-Api-Connect-Id": randomUUID(),
    },
  } as unknown as string[]);
  socket.binaryType = "arraybuffer";

  let text = await new Promise<string>((resolve, reject) => {
    let latest = "";
    const fail = (error: Error) => { clearTimeout(timer); socket.close(); reject(error); };
    const timer = setTimeout(() => fail(new Error("语音识别超时了，再试一次。")), 30_000);
    socket.onopen = () => {
      const request = {
        user: { uid: "dou" },
        audio: { format: "pcm", codec: "raw", rate, bits: 16, channel: 1 },
        request: { model_name: "bigmodel", enable_itn: true, enable_punc: true, enable_ddc: true },
      };
      socket.send(frame(0b0001, 0, true, Buffer.from(JSON.stringify(request))));
      for (let at = 0; at < pcm.length || at === 0; at += packetBytes) {
        const last = at + packetBytes >= pcm.length;
        socket.send(frame(0b0010, last ? 0b0010 : 0, false, pcm.subarray(at, at + packetBytes)));
      }
    };
    socket.onmessage = event => {
      try {
        const { text, last } = readFrame(Buffer.from(event.data as ArrayBuffer));
        if (text !== undefined) latest = text;
        if (last) { clearTimeout(timer); socket.close(); resolve(latest); }
      } catch (error) {
        fail(error as Error);
      }
    };
    socket.onerror = () => console.error("Dou transcribe failed: could not reach Doubao or the key was refused");
    // After a result or a failure this settles nothing; otherwise the service hung up without a last frame.
    socket.onclose = () => { clearTimeout(timer); reject(new Error("语音识别暂时失败了，再试一次。")); };
  });

  for (const [wrong, right] of loadRules(config.lexiconDir ?? process.env.DOU_ASR_LEXICON_DIR ?? join(homedir(), "Projects/Repo/asr-lexicon"))) {
    text = text.replaceAll(wrong, right);
  }
  return { text: text.trim() };
}
