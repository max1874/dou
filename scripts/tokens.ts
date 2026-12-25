// Writes design/tokens.json as Swift constants, so neither app types a colour, a size or a duration by hand, and design/icons
// as the drawings Icon draws. Run after changing either: node scripts/tokens.ts. The paused Android app keeps the look it was
// paused with, in its own Tokens.kt.
import { readFileSync, writeFileSync } from "node:fs";
import { readIcons } from "./icons.ts";

type Tokens = {
  color: Record<string, { light: string; dark: string }>;
  size: Record<string, number>;
  motion: Record<string, number>;
};

const root = new URL("..", import.meta.url).pathname;
const tokens: Tokens = JSON.parse(readFileSync(root + "design/tokens.json", "utf8"));
const note = "Generated from design/tokens.json by scripts/tokens.ts. Do not edit.";
const lines = <T>(group: Record<string, T>, line: (name: string, value: T) => string) =>
  Object.entries(group).map(([name, value]) => "    " + line(name, value)).join("\n");

writeFileSync(root + "packages/apple-client/Sources/DouKit/UI/Tokens.swift", `// ${note}
import SwiftUI

public enum Tokens {
${lines(tokens.color, (name, c) => `public static let ${name} = Color(light: 0x${c.light}, dark: 0x${c.dark})`)}

${lines(tokens.size, (name, value) => `public static let ${name}: CGFloat = ${value}`)}

    public enum Duration {
${lines(tokens.motion, (name, value) => `    public static let ${name}: Double = ${value}`)}
    }
}
`);

const icons = readIcons(root + "design/icons");
writeFileSync(root + "packages/apple-client/Sources/DouKit/UI/IconDrawings.swift", `// Generated from design/icons by scripts/tokens.ts. Do not edit.
extension Icon {
    public enum Kind: Sendable, CaseIterable {
        case ${Object.keys(icons).join(", ")}
    }

    static let drawings: [Kind: Drawing] = [
${Object.entries(icons).map(([name, d]) => `        .${name}: Drawing(body: "${d.body}", cut: "${d.cut}", line: "${d.line}"),`).join("\n")}
    ]
}
`);
