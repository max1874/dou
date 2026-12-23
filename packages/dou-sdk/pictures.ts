export const maxPictureBytes = 4 << 20;

const formats: [string, (bytes: Buffer) => boolean][] = [
  ["jpeg", bytes => bytes.subarray(0, 3).equals(Buffer.of(0xff, 0xd8, 0xff))],
  ["png", bytes => bytes.subarray(0, 4).equals(Buffer.of(0x89, 0x50, 0x4e, 0x47))],
  ["webp", bytes => bytes.subarray(0, 4).toString("latin1") === "RIFF" && bytes.subarray(8, 12).toString("latin1") === "WEBP"],
];

/** The picture as the model takes it, or undefined when these bytes are not one it can see. */
export function pictureData(bytes: Buffer) {
  const format = bytes.length <= maxPictureBytes && formats.find(([, matches]) => matches(bytes))?.[0];
  return format ? `data:image/${format};base64,${bytes.toString("base64")}` : undefined;
}
