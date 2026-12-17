import { existsSync, readdirSync, readFileSync } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";

export type TranscribeConfig = {
  apiKey?: string;
  baseUrl?: string;
  model?: string;
  lexiconDir?: string;
};

const defaultBaseUrl = "https://dashscope.aliyuncs.com";
const defaultModel = "qwen-audio-3.1-asr-flash";
const maxAudioBytes = 8 << 20;
const maxHotwords = 400;

const mimeTypes: Record<string, string> = {
  m4a: "audio/mp4",
  mp4: "audio/mp4",
  aac: "audio/aac",
  wav: "audio/wav",
  mp3: "audio/mpeg",
};

type Lexicon = { hotwords: string[]; rules: [string, string][] };

// DashScope hotword limits: <= 15 characters when containing non-ASCII, else <= 7 words.
const validHotword = (word: string) =>
  word.length > 0 && (/^[\x00-\x7f]*$/u.test(word) ? word.split(/\s+/u).length <= 7 : [...word].length <= 15);

function loadLexicon(dir: string): Lexicon {
  const rules: [string, string][] = [];
  const hotwords: string[] = [];
  if (!dir || !existsSync(dir)) return { hotwords, rules };

  const termsFile = join(dir, "terms.txt");
  if (existsSync(termsFile)) {
    for (const line of readFileSync(termsFile, "utf8").split(/\r?\n/u)) {
      if (line.trimStart().startsWith("#")) continue;
      const [wrong, right] = line.split("\t");
      if (wrong && right && !right.startsWith("#")) rules.push([wrong, right]);
    }
  }

  const seen = new Set<string>();
  const addWord = (raw: string) => {
    const word = raw.split("#")[0]!.trim();
    if (!word || seen.has(word) || !validHotword(word) || hotwords.length >= maxHotwords) return;
    seen.add(word);
    hotwords.push(word);
  };

  // Include replacement targets as hotwords too, plus any explicit hotword lists.
  for (const [, right] of rules) addWord(right);
  const hotwordsDir = join(dir, "hotwords.d");
  if (existsSync(hotwordsDir)) {
    for (const name of readdirSync(hotwordsDir).filter(file => file.endsWith(".txt")).sort()) {
      for (const line of readFileSync(join(hotwordsDir, name), "utf8").split(/\r?\n/u)) addWord(line);
    }
  }
  return { hotwords, rules };
}

function extractText(payload: unknown): string {
  const data = payload as {
    output?: {
      text?: string;
      choices?: { message?: { content?: string | { text?: string }[] } }[];
    };
    choices?: { message?: { content?: string | { text?: string }[] } }[];
  };
  if (typeof data?.output?.text === "string") return data.output.text.trim();
  const content = data?.output?.choices?.[0]?.message?.content ?? data?.choices?.[0]?.message?.content;
  if (typeof content === "string") return content.trim();
  if (Array.isArray(content)) {
    return content.map(part => (typeof part?.text === "string" ? part.text : "")).join("").trim();
  }
  return "";
}

/**
 * Synchronous speech-to-text through Alibaba Cloud Bailian (Qwen-Audio ASR Flash) with optional local lexicon hotwords
 * and post-replacement rules (`~/Projects/Repo/asr-lexicon` by default).
 */
export async function transcribeAudio(
  audio: Buffer,
  rawFormat = "m4a",
  config: TranscribeConfig = {},
): Promise<{ text: string }> {
  const apiKey = (config.apiKey ?? process.env.DOU_ASR_API_KEY ?? process.env.DASHSCOPE_API_KEY ?? "").trim();
  if (!apiKey) throw new Error("主 Mac 还没配置语音转写密钥（DOU_ASR_API_KEY）。");
  if (!audio.length) throw new Error("这段录音是空的。");
  if (audio.length > maxAudioBytes) throw new Error("这段录音太长了，分两次说吧。");

  const format = rawFormat.trim().toLowerCase() in mimeTypes ? rawFormat.trim().toLowerCase() : "m4a";
  const mime = mimeTypes[format]!;
  const base = (config.baseUrl ?? process.env.DOU_ASR_BASE_URL ?? process.env.DASHSCOPE_BASE_URL ?? defaultBaseUrl).replace(/\/+$/u, "");
  const model = (config.model ?? process.env.DOU_ASR_MODEL ?? defaultModel).trim() || defaultModel;
  const lexicon = loadLexicon(config.lexiconDir ?? process.env.DOU_ASR_LEXICON_DIR ?? join(homedir(), "Projects/Repo/asr-lexicon"));

  const dataUri = `data:${mime};base64,${audio.toString("base64")}`;
  const response = await fetch(`${base}/api/v1/services/aigc/multimodal-generation/generation`, {
    method: "POST",
    signal: AbortSignal.timeout(30_000),
    headers: {
      Authorization: `Bearer ${apiKey}`,
      "Content-Type": "application/json",
    },
    body: JSON.stringify({
      model,
      input: {
        messages: [
          { role: "user", content: [{ type: "input_audio", input_audio: { data: dataUri } }] },
        ],
      },
      parameters: {
        format,
        asr_options: { enable_itn: true },
        ...(lexicon.hotwords.length ? { vocabulary: Object.fromEntries(lexicon.hotwords.map(word => [word, 4])) } : {}),
      },
    }),
  });

  if (!response.ok) {
    const detail = (await response.text().catch(() => "")).slice(0, 300);
    console.error(`Dou transcribe failed (${response.status}):`, detail);
    throw new Error("语音识别暂时失败了，再试一次。");
  }

  let text = extractText(await response.json());
  for (const [wrong, right] of lexicon.rules) {
    if (text.includes(wrong)) text = text.replaceAll(wrong, right);
  }
  return { text: text.trim() };
}
