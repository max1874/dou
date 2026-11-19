import { readdirSync, readFileSync } from "node:fs";
import { posix } from "node:path";
import { fileURLToPath } from "node:url";
import ts from "typescript";

const allowedImports = {
  "client.ts": ["local.ts", "model.ts", "service.ts",
    "node:child_process", "node:fs", "node:fs/promises", "node:os", "node:path",
    "node:readline", "node:timers/promises", "node:url", "node:util"],
  "local.ts": ["node:crypto", "node:fs/promises", "node:os", "node:path", "node:net"],
  "service.ts": ["agent.ts", "model.ts", "workspace.ts", "state.ts", "local.ts", "trace.ts", "feishu.ts", "schedule.ts", "apps.ts", "images.ts",
    "node:fs/promises", "node:net", "node:events"],
  "agent.ts": ["model.ts", "workspace.ts", "state.ts", "trace.ts", "schedule.ts", "images.ts"],
  "schedule.ts": ["node:crypto"],
  "apps.ts": ["model.ts", "state.ts", "relay.ts", "node:crypto", "node:events", "node:fs/promises", "node:http", "node:path"],
  "relay.ts": ["apps.ts", "node:crypto", "node:fs/promises", "node:path"],
  "images.ts": ["node:child_process", "node:crypto", "node:fs/promises", "node:path", "node:util"],
  "trace.ts": ["node:fs", "node:path"],
  "feishu.ts": ["@larksuiteoapi/node-sdk", "node:stream"],
  "model.ts": [],
  "workspace.ts": ["model.ts", "schedule.ts", "node:child_process", "node:fs", "node:fs/promises", "node:path"],
  "state.ts": ["agent.ts", "node:fs", "node:path"],
};

const root = fileURLToPath(new URL("../src/", import.meta.url));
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

for (const entry of readdirSync(root, { recursive: true, withFileTypes: true })) {
  if (!/\.(?:[cm]?[jt]s|[jt]sx)$/u.test(entry.name)) continue;
  const file = posix.join(entry.parentPath, entry.name);
  const name = posix.relative(root, file);
  if (!entry.isFile() || !Object.hasOwn(allowedImports, name)) {
    report("src/" + name, "classify this module in the architecture map and lint");
    continue;
  }
  const source = ts.createSourceFile(name, readFileSync(file, "utf8"), ts.ScriptTarget.Latest, true);
  const allowed = allowedImports[name];
  for (const diagnostic of source.parseDiagnostics) {
    report("src/" + name, ts.flattenDiagnosticMessageText(diagnostic.messageText, "\n"));
  }
  function visit(node) {
    const reference = moduleReference(node);
    if (reference) {
      const { line } = source.getLineAndCharacterOfPosition(reference.getStart(source));
      const location = `src/${name}:${line + 1}`;
      if (!ts.isStringLiteralLike(reference)) {
        report(location, "use a literal module path so the dependency can be checked");
      } else {
        const specifier = reference.text;
        const target = specifier.startsWith(".") ? posix.join(posix.dirname(name), specifier) : specifier;
        if (!allowed.includes(target)) report(location, `dependency on ${specifier} crosses the module boundary`);
        if (name === "state.ts" && target === "agent.ts" &&
            !(ts.isImportDeclaration(node) && node.importClause?.isTypeOnly) && !ts.isImportTypeNode(node)) {
          report(location, "state may only import types from the agent");
        }
      }
    }
    ts.forEachChild(node, visit);
  }
  visit(source);
}

if (errors) process.exitCode = 1;
else console.log("Dou module dependencies match the architecture.");
