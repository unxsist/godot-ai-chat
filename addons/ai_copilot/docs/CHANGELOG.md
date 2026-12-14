# Changelog

## 1.1.0

A big reliability and usability release. The headline fix: **the agent no longer stops after its first reply.**

### Fixed: "answers once, then nothing"
- Tool calls from providers that send `content: null` (OpenAI, and others) are parsed correctly; previously the agent could stop right after its first message.
- HTTP and provider errors are always shown, as a card with **Retry**, **Open Settings** or **View log**, instead of failing silently.
- A chat interrupted mid-tool-call (stop, crash or editor restart) is repaired automatically, so the next message doesn't fail with a provider error.
- Models that reject `temperature` or `max_tokens` (GPT-5, o-series, current Claude models) are detected and the request is adapted automatically.
- A reply cut off mid-tool-call is recovered instead of breaking the conversation.
- If the model says it will do something but doesn't call a tool, it gets one reminder to continue.
- Local models (Ollama / LM Studio): a warning when the server's context length is too small for the agent's instructions, the most common cause of "it stops after one answer".
- Shell commands and test runs no longer freeze the editor, and **Stop** interrupts them.
- 1.0.x added an autoload that also ran inside your game; it's removed automatically.

### New
- **Undo and review every request.** After a request that changed something you get a *“3 files changed · Review · Undo”* row. **Review** shows a diff per file; **Undo** restores the files, removes files the agent created and reverts project settings (also after restarting the editor). `/undo` undoes the latest one.
- **MCP server** (Settings → Integrations, off by default): Claude Code, Codex, Cursor, VS Code, Gemini CLI and other MCP clients can use the Godot tools. Copy-paste setup for each client, a status line in the dock, and Review/Undo for their changes. Local connections only, web pages are refused, and an optional token for shared computers.
- **Plan mode**: the agent investigates and proposes a plan without changing anything, then **Implement this plan**.
- **`@` file mentions** with autocomplete (the file's contents are sent along), and a **`/` command menu**: `/undo`, `/fix`, `/plan`, `/init`, `/compact`, `/model`, `/retry`, `/new`, `/copy`, `/settings`, `/help`.
- **`/init`** writes an `AGENTS.md` that describes your project, which the agent then reads in every chat.
- **Fix errors from your own test runs.** When a game you played from the editor logs errors, a bar offers **Fix it**. New tool `get_game_log` reads the last run's errors and output.
- **Paste images** (Ctrl+V) or drop image files into the message box, for models that can see images.
- The taskbar flashes when the agent finishes or needs approval while you're in another window.
- Up/Down in the empty message box recalls earlier messages.
- **Ask / Auto mode** in the toolbar. Ask shows a diff for every change, with **Approve**, **Approve all** and **Reject** (optionally with a note telling the agent what to do instead).
- **Multiple chats** with history, saved per project. Also **Copy chat as Markdown** and **Regenerate**.
- **Editor awareness**: every message includes the open scene, selected nodes, current script and caret line.
- **Right-click menus** in the script editor (*Explain*, *Find and fix problems*, *Add to chat*), FileSystem and Scene docks. Drag and drop files and nodes into the message box.
- **Queue messages** while the agent works; they're delivered at the next step.
- **Quick model switch** from the toolbar (recent models).
- **Scene tools**: `get_scene_tree`, `set_node_properties`, `remove_node`. Edits to an open scene are undoable with Ctrl+Z.
- **`godot_docs`**: looks up classes, methods, properties and signals for the running Godot version, including your own `class_name` scripts.
- **`check_scripts`**, plus an automatic compile check after every script edit, so errors go straight back to the agent.
- **`run_and_capture`** reports runtime errors with file and line, plus the game's last printed output.
- **Project rules**: the agent follows `AGENTS.md` / `AI_COPILOT.md` in your project root, and custom instructions from Settings.
- `edit_file` tolerates the usual model slips: tabs vs spaces, copied line numbers, trailing whitespace. When it can't find the text, it shows the closest lines.
- `grep` with regular expressions, `rename_file` that moves `.uid`/`.import` files, `delete_file` that closes the open tab.
- Long conversations are summarized automatically near the context limit, and the context window is filled in for known models.
- **Test connection** checks that the model supports tool calling. **Fetch** lists models from the provider.

### Improved
- Redesigned dock that follows your editor theme (dark, light, custom accent) and fits narrow docks: streaming with a thinking indicator, collapsible reasoning, compact tool rows with result summaries and expandable diffs, code blocks with editor highlighting and Copy, proper Markdown lists.
- Script edits appear in the open script tab immediately, with no "file changed on disk" prompts, even for several edits in a row.
- Settings are stored once for all projects in the editor config folder (never in your project), split into Connection, Behavior and Advanced tabs. 1.0.x settings are imported automatically.
- Logs redact API keys; **Verbose logging** for troubleshooting; **⋮ → Report a problem**.
- New icon and artwork.

## 1.0.1
- Packaging: `README.md` and `LICENSE` now ship inside the `addons/ai_copilot/` folder, and the release archive contains only the addon (no `.gitignore`). Per Asset Library review feedback.

## 1.0.0
First stable release.

### Highlights
- **Agentic chat dock** — a Copilot/Claude-style sidebar in the Godot 4.7 editor. The agent plans, calls tools over multiple rounds, checks its own work, and stops when done.
- **15+ LLM providers** via a provider picker: OpenAI, OpenRouter, Anthropic, Google Gemini, DeepSeek, Groq, Fireworks, Together AI, xAI (Grok), Mistral, Cerebras, DeepInfra, Moonshot, Ollama, LM Studio, and a generic OpenAI-compatible (custom) endpoint. Live `/models` fetching; local providers work over http and custom ports with no API key.
- **Inline diff approvals** — approve mode shows a colored before/after diff for every `write_file` / `edit_file` before it's applied, with an Expand button for the full side-by-side view.
- **Runtime error capture** — the `run_and_capture` tool plays the game (or a scene) in a time-limited process and reports runtime errors/warnings (null refs, index errors, `push_error`) with file:line and GDScript backtrace — bugs that compile-checks can't catch.
- **Native-feeling UI** — dark chat dock with token streaming, live markdown (bold/italic/code/links/lists), syntax-highlighted code blocks, grouped tool pills, and a live plan panel. Editor-scaled fonts.

### Tools
`read_file`, `list_files`, `glob`, `grep`, `write_file`, `edit_file`, `delete_file`, `rename_file`, `run_command`, `create_scene`, `add_node`, `run_scene`, `run_project`, `run_and_capture`, `open_script`, `get_open_scenes`, `check_scripts`, `viewport_screenshot`, `project_get_setting`, `project_set_setting`, `project_add_input_action`, `todowrite`.

### Also included
- Approve/allow-shell/temperature/context-window and other options under a Connection / Advanced settings split.
- Session persistence across editor restarts and automatic conversation compaction near the context window.
- Vision support (viewport screenshot) when a vision model is configured.
- Sandboxed to `res://`; the agent cannot touch its own addon folder.
- Public tool-registration API for adding your own tools.
