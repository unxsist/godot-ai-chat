# Manual release checklist

Run in a fresh project on the oldest and newest supported Godot 4.x, on Windows and Linux/macOS.
Use one cloud model (e.g. OpenAI or Anthropic) and one local model (Ollama or LM Studio).

## Setup and first run
- [ ] Enable the plugin. The **AI Copilot** dock appears on the right with the robot icon. Nothing is added to Project Settings → Autoload.
- [ ] With no settings, the dock shows "Connect a model to get started". Sending a message shows a setup card (not an error from the provider).
- [ ] Settings → pick provider, paste key, **Fetch** lists models, **Choose…** filters them, **Test connection** reports tool support.
- [ ] Save, restart the editor: settings, chat history and the open chat are restored. Open a second project: settings are shared, chats are not.
- [ ] Upgrading from 1.0.x: old settings are imported; the old `AiCopilot` autoload is removed.

## The agent keeps working (the 1.0 bug)
- [ ] Ask: "Create a player script with movement and jumping, then a scene that uses it". The agent makes several tool calls in a row and finishes with a summary. It does not stop after the first reply.
- [ ] Same with a local model with a small context (Ollama default): a warning about the context length appears.
- [ ] Wrong API key: an error card with **Open Settings** appears; after fixing it, **Retry** continues.
- [ ] Press **Stop** during a tool call, then send a new message: no provider error about missing tool results.
- [ ] Send a message while the agent is working: it's marked "queued" and delivered at the next step.

## Ask mode
- [ ] Each edit shows an approval card with a diff; **Side by side** opens the full diff.
- [ ] **Reject** with a note: the agent reads the note and tries something else.
- [ ] **Approve all** approves the rest of the turn. Switching to **Auto** applies changes without asking.

## Editor integration
- [ ] Edit an open script via the agent several times quickly: the script tab always shows the new text, no "file changed on disk" dialog, no unsaved marker.
- [ ] An edit with a syntax error is reported back ("The script has errors") and the agent fixes it.
- [ ] Add a node to the open scene via the agent, then press Ctrl+Z in the editor: the node is removed.
- [ ] Script editor right-click → AI Copilot → *Explain* / *Find and fix problems* / *Add to chat*. FileSystem and Scene dock → *Add to AI Copilot chat*. Drag a file and a node into the message box.
- [ ] Ask "What's wrong with the scene I have open?" with a node selected: the agent knows which scene and node.

## Undo, review and plan
- [ ] After a request that edits a script, creates a script and changes a project setting, the "3 files changed" row appears. **Review** shows the diffs; **Undo** restores the script, deletes the new one (and its `.uid`) and reverts the setting. The row then says "Changes undone", also after restarting the editor.
- [ ] Edit a file yourself after the agent changed it, then **Undo**: the confirmation warns that the file changed since.
- [ ] Ask the agent to rename a large asset (over 4 MB, e.g. a .glb or .wav), then **Undo**: the asset is back under its old name and still opens. Same for deleting one.
- [ ] With unsaved changes in an open scene, let the agent edit that scene, then **Undo**: your unsaved changes were saved first and are kept.
- [ ] **Plan** mode: the agent reads but doesn't change anything; **Implement this plan** switches back and does the work.
- [ ] `@` shows matching files; the chosen file's contents reach the agent. `/` shows the command list; `/undo`, `/fix`, `/init`, `/compact` work.
- [ ] Paste a screenshot (Ctrl+V) with a vision model: it shows in the message and the model describes it. Without vision: a clear message, and the image stays in the box.

## MCP server
- [ ] Settings → Integrations → turn it on, Save. The dock shows "MCP server ready on port 6550". With a second editor on the same port: a clear "port in use" message.
- [ ] `claude mcp add --transport http godot http://127.0.0.1:6550/mcp`, then in Claude Code: "use the godot tools to show the open scene's tree", and "add a Label to the main scene". The dock shows "Claude Code · N tool calls" and a changes row with Undo.
- [ ] Send a chat message after Claude Code changed files: its changes row moves into the chat, above this request's own changes.
- [ ] Turn on **Require a token**, Save: the client fails until it's re-added with the new URL (ending in `?token=…`), then works again.
- [ ] Same with Cursor or VS Code using the JSON from the Integrations tab.

## Run and debug
- [ ] Add a script with `null.queue_free()` to a scene and ask the agent to test it: `run_and_capture` reports the error with file and line.
- [ ] Play that scene yourself (F6) and close it: a "The game logged 1 error · Fix it" bar appears; **Fix it** sends the log to the agent.
- [ ] `run_command` (e.g. `git status`) works; on Windows it uses PowerShell. A long command can be stopped with **Stop**.

## UI
- [ ] Narrow the dock to its minimum width: nothing is cut off at the right edge (toolbar, tool rows, error cards, approval card, composer).
- [ ] Switch the editor to a light theme: the dock and icons stay readable.
- [ ] Long chat: older messages are summarized automatically near the context limit; the conversation continues.
