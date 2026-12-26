import { readdirSync, readFileSync } from "node:fs";
import { posix } from "node:path";
import { fileURLToPath } from "node:url";
import ts from "typescript";

const groups = [
  {
    label: "src",
    root: fileURLToPath(new URL("../src/", import.meta.url)),
    allowedImports: {
      "client.ts": ["local.ts", "harness.ts", "service.ts", "node:fs/promises", "node:os", "node:path", "node:url", "node:util"],
      "local.ts": ["node:crypto", "node:fs/promises", "node:os", "node:path", "node:net"],
      "service.ts": ["agent.ts", "bridge.ts", "harness.ts", "plugins.ts", "../plugins/mail/index.ts", "../packages/dou-sdk/index.ts", "../packages/dsh-sdk/index.ts", "../packages/claude-sdk/index.ts", "../packages/codex-sdk/index.ts", "workspace.ts", "state.ts", "local.ts", "trace.ts", "feishu.ts", "schedule.ts", "consolidation.ts", "apps.ts", "images.ts", "memory.ts", "push.ts", "transcribe.ts",
        "node:fs/promises", "node:net", "node:events", "node:os", "node:path", "node:url"],
      "agent.ts": ["bridge.ts", "harness.ts", "plugins.ts", "workspace.ts", "state.ts", "trace.ts", "schedule.ts", "images.ts", "memory.ts"],
      "bridge.ts": ["harness.ts", "node:crypto", "node:events", "node:fs/promises", "node:net", "node:path"],
      "plugins.ts": ["harness.ts", "node:fs/promises", "node:os", "node:path"],
      "harness.ts": [],
      "memory.ts": ["schedule.ts", "node:fs", "node:path"],
      "schedule.ts": ["node:crypto"],
      "consolidation.ts": ["schedule.ts"],
      "devices.ts": ["node:crypto", "node:fs", "node:path"],
      "apps.ts": ["devices.ts", "harness.ts", "state.ts", "relay.ts", "node:crypto", "node:events", "node:fs/promises", "node:http", "node:path"],
      "relay.ts": ["apps.ts", "node:crypto", "node:fs/promises", "node:path"],
      "images.ts": ["node:child_process", "node:crypto", "node:fs/promises", "node:path", "node:util"],
      "trace.ts": ["node:fs", "node:path"],
      "feishu.ts": ["@larksuiteoapi/node-sdk", "node:stream"],
      "workspace.ts": ["harness.ts", "schedule.ts", "node:child_process", "node:fs", "node:fs/promises", "node:path"],
      "state.ts": ["agent.ts", "node:fs", "node:path"],
      "push.ts": ["harness.ts", "node:crypto", "node:fs", "node:http2", "node:path"],
      "transcribe.ts": ["node:fs", "node:os", "node:path"],
    },
  },
  {
    label: "packages/dou-sdk",
    root: fileURLToPath(new URL("../packages/dou-sdk/", import.meta.url)),
    allowedImports: {
      "index.ts": ["exec.ts", "fs.ts", "loop.ts", "model.ts", "skills.ts", "types.ts"],
      "loop.ts": ["exec.ts", "fs.ts", "model.ts", "skills.ts", "types.ts", "web.ts"],
      "model.ts": ["types.ts", "web.ts"],
      "pictures.ts": [],
      "web.ts": ["pictures.ts", "node:dns", "node:http", "node:https", "node:net", "node:stream", "node:zlib"],
      "fs.ts": ["pictures.ts", "types.ts", "node:fs/promises", "node:path"],
      "skills.ts": ["types.ts", "node:fs", "node:path"],
      "exec.ts": ["types.ts", "node:child_process"],
      "types.ts": [],
    },
  },
  {
    label: "packages/dsh-sdk",
    root: fileURLToPath(new URL("../packages/dsh-sdk/", import.meta.url)),
    allowedImports: {
      "index.ts": ["node:child_process", "node:fs", "node:os", "node:path"],
    },
  },
  {
    label: "packages/claude-sdk",
    root: fileURLToPath(new URL("../packages/claude-sdk/", import.meta.url)),
    allowedImports: {
      "index.ts": ["node:child_process", "node:fs", "node:os", "node:path"],
    },
  },
  {
    label: "packages/codex-sdk",
    root: fileURLToPath(new URL("../packages/codex-sdk/", import.meta.url)),
    allowedImports: {
      "index.ts": ["node:child_process", "node:fs", "node:os", "node:path"],
    },
  },
  {
    label: "plugins/mail",
    root: fileURLToPath(new URL("../plugins/mail/", import.meta.url)),
    allowedImports: {
      "index.ts": ["../../src/plugins.ts", "gmail.ts"],
      "gmail.ts": ["sanitize.ts", "node:crypto", "node:events", "node:fs/promises", "node:http", "node:path"],
      "sanitize.ts": [],
    },
  },
];

let errors = 0;

function report(location, message) {
  console.error(`${location}: ${message}`);
  errors++;
}

function moduleReference(node) {
  if (ts.isImportDeclaration(node) || ts.isExportDeclaration(node)) return node.moduleSpecifier;
  if (ts.isExternalModuleReference(node)) return node.expression;
  if (ts.isImportTypeNode(node) && ts.isLiteralTypeNode(node.argument)) return node.argument.literal;
  if (ts.isCallExpression(node) &&
      (node.expression.kind === ts.SyntaxKind.ImportKeyword ||
       (ts.isIdentifier(node.expression) && node.expression.text === "require"))) {
    return node.arguments[0] ?? node;
  }
}

for (const { label, root, allowedImports } of groups) {
  for (const entry of readdirSync(root, { recursive: true, withFileTypes: true })) {
    if (!/\.(?:[cm]?[jt]s|[jt]sx)$/u.test(entry.name)) continue;
    const file = posix.join(entry.parentPath, entry.name);
    const name = posix.relative(root, file);
    if (!entry.isFile() || !Object.hasOwn(allowedImports, name)) {
      report(`${label}/${name}`, "classify this module in the architecture map and lint");
      continue;
    }
    const source = ts.createSourceFile(name, readFileSync(file, "utf8"), ts.ScriptTarget.Latest, true);
    const allowed = allowedImports[name];
    for (const diagnostic of source.parseDiagnostics) {
      report(`${label}/${name}`, ts.flattenDiagnosticMessageText(diagnostic.messageText, "\n"));
    }
    function visit(node) {
      const reference = moduleReference(node);
      if (reference) {
        const { line } = source.getLineAndCharacterOfPosition(reference.getStart(source));
        const location = `${label}/${name}:${line + 1}`;
        if (!ts.isStringLiteralLike(reference)) {
          report(location, "use a literal module path so the dependency can be checked");
        } else {
          const specifier = reference.text;
          const target = specifier.startsWith(".") ? posix.join(posix.dirname(name), specifier) : specifier;
          if (!allowed.includes(target)) report(location, `dependency on ${specifier} crosses the module boundary`);
          if (label === "src" && name === "state.ts" && target === "agent.ts" &&
              !(ts.isImportDeclaration(node) && node.importClause?.isTypeOnly) && !ts.isImportTypeNode(node)) {
            report(location, "state may only import types from the agent");
          }
        }
      }
      ts.forEachChild(node, visit);
    }
    visit(source);
  }
}

if (errors) process.exitCode = 1;
else console.log("Dou module dependencies match the architecture.");
