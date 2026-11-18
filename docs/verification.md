# Verification and regressions

## Before implementing a feature

Name the user-visible behavior, the module that owns it, and what must become false if it breaks. Add or update a scenario below before changing a boundary or adding a capability. Use fixed inputs and an expected result taken from the spec or source, not from the implementation output. If an invariant is already covered, reuse its scenario.

For a change on the main user path, exercise the actual command or client using the revision you intend to ship. Record the revision, environment, inputs, expected and observed outcome, and any gap. Keep machine-specific transcripts under the local task artifacts, outside Git. Use an observation from the product or an independent verifier to confirm the outcome. A build, an exit code, or the model saying that it succeeded is not acceptance.

| Scenario | How to observe it | What should fail if broken |
| --- | --- | --- |
| V1. Chat while a task runs | Keep a model-backed lookup open, send a chat follow-up, then let the task finish. Confirm the follow-up uses the first turn's context. | The chat reply must arrive while the lookup is still pending. A serial implementation would not reply before the lookup is released. |
| V2. A result comes from the actual note | Use a known source the prompt does not reveal. Compare the returned fact and cited path against the note and actual read record. If a line number or quotation is shown, check it separately. | Wrong answer, missing read, wrong citation, or wrong line fails even if the other fields are right. |
| V3. Disconnect and reconnect | Disconnect with a task in progress, check that the original worker still runs, and reconnect with plain `dou`. Observe the same task ID and result. | Work that dies with the terminal or a new process that merely starts clean fails. |
| V4. Recover after a crash | Interrupt the background service after a task has started; observe a new service, the same task ID, a replay attempt, and the finished result. Confirm a previously completed result is still available. | Reset state, a new ID, lost result, or no finished replay fails. |
| V5. Cold start like a user | Start the installed `dou` command with no running service and no manually injected provider variables. Supply only the normal machine launcher. Then reconnect to the same service. | Falling back to an existing service or requiring a long command with an injected key fails. A local command verifies startup and IPC; a live response is needed to establish that the provider actually works. |
| V6. The router knows the workspace | Ask something the root `AGENTS.md` states. Confirm the reply shows a quoted line whose number matches `grep -n`, and that the model request carried both root files. Have the model cite an invented quotation and a note it was not given. | A router prompt without the root files, a wrong line, or an accepted invalid quotation fails. |
| V7. Tasks stay in view | Run three lookups, one of which the provider rejects. On the next turn, inspect the model request: all three tasks present, the failed one in full, the oldest as a short entry; `read_task` returns its saved answer. Confirm the worker's first message holds the user's words verbatim. | A failed task the router cannot see, or a worker that got only the router's restatement, fails. |
| V8. A temporary provider failure | Have the provider answer 429 twice and then succeed, and separately answer 400. | The first lookup must finish after exactly two refused attempts; the second must fail after one request. |
| V9. A change lands once, as one commit | In a git workspace, ask Dou to record something. Compare the note with the request, and read `git log` and `git status`. Then crash the service after a task has edited a note and before it finishes. | The note must hold the change once, in one commit that contains only that note and carries the user's message, with a clean working tree. After the crash the task must be reported unfinished with the note listed as uncommitted, and the model must not be asked to continue it. |
| V10. The tools stay inside the workspace | Have the model write above the workspace, into a hidden directory, to a file that is not a note, over an existing note, and to an `AGENTS.md`; edit a note it has not read; cite one it has not read; create a note named `*.md` next to an uncommitted note of the user's. | Each refused call must leave nothing written, the commit must hold only the note the task created, and the task must still be able to finish. |

A controlled model can hold a lookup open to verify ordering, isolation, and recovery. It cannot establish real model routing or answer quality. Use a real provider run for a change that affects those outcomes. Use isolated state and known identities for boundary checks.

## After a mistake

Record the concrete failure and the observation that should have caught it. Reproduce it with comparable inputs. Prefer removing the failure mode through structure; then encode the smallest guard that can detect the old failure. Put static rules in the architecture lint, and runtime rules in the relevant acceptance scenario. Record which guard exists and which is still proposed. Do not turn a symptom into a permanent prose rule and call it fixed.

| Failure | What let it through | Guard |
| --- | --- | --- |
| A successful isolated run did not mean plain `dou` could cold-start. An ordinary terminal got `set DOU_API_KEY or select a local model endpoint`. | The earlier real run injected credentials and stopped its isolated service. It did not exercise the user's cold-start entry point. | **V5**, with the installed command, empty service state and no injected provider variables. The machine launcher now supplies credentials. |
| A recovered lookup returned the correct shortcut but cited line 37 instead of line 30. | The read trace proved which file was opened. It did not prove that a line number in the model's prose matched the file. | The worker now submits a quotation with `cite_note`; the workspace accepts it only from a note read in that task, where it occurs on exactly one line, and renders that line. A missing, invented or ambiguous quotation is rejected. **V2** with a substitute model checks the rejections and the rendered line against `grep -n`; a live run checks that the model calls the tool. |

## Static check

On a remote runner, use `npm ci --ignore-scripts` and `npm run lint`. The lint parses TypeScript imports and checks the documented module dependencies. It rejects an unclassified source module, a dependency outside its allowed boundary, and a computed module path the checker cannot classify. To verify the guard, the current tree should pass, then adding `import "./workspace.ts";` to `src/client.ts` in a disposable copy should fail with that path and line in the diagnostic.

Run repository lint and test suites off Max's machines. Dou has no CI workflow yet; the command is available for a remote runner and is not an enforced merge or push gate. Runtime acceptance on the Mac remains an exercise of the product itself.
