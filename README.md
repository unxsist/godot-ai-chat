<div align="center">

<img src="docs/images/featured.png" alt="AI Copilot" width="900"/>

# AI Copilot for Godot

**An AI coding agent that works inside the Godot editor.**
It reads your project, edits scripts and scenes, runs the game, reads the errors and fixes them.
You see every change, and you can approve each one first.

[![Godot Asset Store](https://img.shields.io/badge/Godot_Asset_Store-Install-478CBF?logo=godotengine&logoColor=white)](https://store.godotengine.org/asset/unxsist/ai-copilot/)
[![Godot 4.7](https://img.shields.io/badge/Godot-4.7-478CBF?logo=godotengine&logoColor=white)](https://godotengine.org)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)
[![100% GDScript](https://img.shields.io/badge/100%25-GDScript-355570?logo=godotengine&logoColor=white)](https://godotengine.org)

<br/>

<img src="docs/images/editor.png" alt="AI Copilot in the Godot editor, after adding a double jump to a player script" width="900"/>

</div>

## What it does

Ask for something in plain language — *"add a double jump"*, *"why does the game crash when I pick up a coin?"*, *"make a main menu with Play and Quit"* — and the agent does the work:

- **Reads before it writes.** It searches and reads your scripts and scenes, checks the Godot docs for the exact API, and follows your project's own rules.
- **Edits scripts and scenes.** Script edits show up in the open editor tab immediately. Scene edits on an open scene go through the editor's undo history, so **Ctrl+Z** works.
- **Checks its own work.** Every script it writes is compiled right away; errors go straight back to the agent to fix.
- **Runs the game and reads the errors.** `run_and_capture` plays a scene for a few seconds and reports runtime errors (null references, bad indices, `push_error`) with file and line.
- **Asks first, if you want.** In **Ask** mode every file edit, scene change and command waits for your approval, with a diff. Switch to **Auto** in the toolbar to let it work uninterrupted, or to **Plan** to get a plan before anything changes.
- **Every change can be undone.** After each request you get a *“3 files changed · Review · Undo”* row. **Review** shows the diff of everything that request changed; **Undo** puts the files (and project settings) back.
- **Works with your other AI tools.** Turn on the built-in **MCP server** and Claude Code, Codex, Cursor, VS Code or Gemini CLI can use the Godot tools too: edit scenes, look up the API, run the game and read its errors.

<div align="center">
<img src="docs/images/approve.png" alt="Approval card showing the diff of a proposed edit, with Approve, Approve all and Reject buttons" width="900"/>
<br/><sub>Ask mode: review the diff, then approve, approve all, or reject with a note telling the agent what to do instead.</sub>
</div>

## Quick start

1. Install from the [Godot Asset Store](https://store.godotengine.org/asset/unxsist/ai-copilot/), or copy `addons/ai_copilot/` into your project's `addons/` folder.
2. Enable it: **Project → Project Settings → Plugins → AI Copilot**.
3. Open the **AI Copilot** dock (right side), click **Open Settings**, choose a provider, paste your API key, pick a model, and click **Test connection**.
4. Type what you want and press **Enter**.

Settings are saved once for all your projects, so you only do this once.

## Providers

| Cloud | Gateway | Local (no API key) |
|---|---|---|
| OpenAI · Anthropic (Claude) · Google Gemini · DeepSeek · Groq · Fireworks AI · Together AI · xAI (Grok) · Mistral AI · Cerebras · DeepInfra · Moonshot (Kimi) | OpenRouter | Ollama · LM Studio |

Plus **OpenAI-compatible (custom URL)** for anything else that speaks `/chat/completions` with tool calling (vLLM, llama.cpp server, LiteLLM, Azure, …).

The agent needs a model that supports **tool calling**. Strong coding models give the best results. **Test connection** checks both the connection and tool support. Model quirks (for example, a model that rejects `temperature` or `max_tokens`) are detected and handled automatically.

## Working with it

- **Editor context.** Each message includes what you're looking at: the open scene, the selected nodes, the current script and cursor line. "Fix this function" works without naming files.
- **Right-click menus.** In the script editor: *AI Copilot → Explain / Find and fix problems / Add to chat*. In the FileSystem and Scene docks: *Add to AI Copilot chat*. You can also drag files and nodes into the message box.
- **Keep typing while it works.** Messages sent while the agent is busy are queued and delivered at the next step.
- **Multiple chats.** The history button (top left) switches between earlier chats. Use **New chat** (+) to start a new one. Chats are saved per project.
- **Quick model switch.** Click the model name in the toolbar to switch between models you've used recently.
- **Mention files with `@`.** Type `@` and pick a file; its contents are sent along with your message. Dragging files into the message box does the same.
- **Paste images.** Paste a screenshot (Ctrl+V) or drop an image file into the message box, for models that can see images.
- **Plan first.** In **Plan** mode (toolbar) the agent investigates and proposes a plan without changing anything; press **Implement this plan** when it looks right.
- **Fix what broke when you played.** When a game you started from the editor logs errors, a bar offers **Fix it**. The agent can also read the last run's log itself (`get_game_log`).
- **Commands.** Type `/` for a list: `/undo`, `/fix`, `/plan`, `/init` (writes an `AGENTS.md` describing your project), `/compact`, `/model`, `/retry`, `/new`, `/copy`, `/settings`, `/help`.
- **Notifications.** If you switch to another window, the taskbar flashes when the agent finishes or needs your approval.
- **Project rules.** Put an `AGENTS.md` (or `AI_COPILOT.md`) in your project root with conventions like *"use static typing"* or *"signals over polling"*. The agent follows them. There is also a *Custom instructions* field in Settings → Behavior.

### Tools the agent can use

| Area | Tools |
|---|---|
| Files | `read_file` · `list_files` · `glob` · `grep` · `write_file` · `edit_file` · `delete_file` · `rename_file` |
| Scenes | `get_scene_tree` · `create_scene` · `add_node` · `set_node_properties` · `remove_node` |
| Run & debug | `run_and_capture` · `get_game_log` · `run_project` · `run_scene` · `stop_project` · `check_scripts` |
| Project | `get_project_info` · `project_get_setting` · `project_set_setting` · `project_add_input_action` |
| Editor | `get_editor_state` · `open_in_editor` · `godot_docs` · `take_screenshot` (vision models) |
| Other | `run_command` (can be turned off) · `todowrite` (a visible plan for longer tasks) |

The agent can only touch files inside your project (`res://`), never the plugin's own folder. The shell tool refuses commands that leave the project folder or start Godot, and in Ask mode every command needs your approval. Changes made with tools can be undone from the chat; changes made by shell commands can't.

## Use it from Claude Code, Codex, Cursor, … (MCP)

AI Copilot can expose its Godot tools to other AI agents through the [Model Context Protocol](https://modelcontextprotocol.io). You don't need an API key in Godot for this: the other agent uses its own model.

1. **Settings → Integrations →** *Run the MCP server while this project is open*, then **Save**. (Or **⋮ → Connect Claude Code, Cursor, … (MCP)**.)
2. Connect your agent. With the default port:

   | Client | How |
   |---|---|
   | Claude Code | `claude mcp add --transport http godot http://127.0.0.1:6550/mcp` |
   | Codex CLI | `codex mcp add godot --url http://127.0.0.1:6550/mcp` |
   | Gemini CLI | `gemini mcp add --transport http godot http://127.0.0.1:6550/mcp` |
   | Cursor | `.cursor/mcp.json`: `{"mcpServers": {"godot": {"url": "http://127.0.0.1:6550/mcp"}}}` |
   | VS Code | `.vscode/mcp.json`: `{"servers": {"godot": {"type": "http", "url": "http://127.0.0.1:6550/mcp"}}}` |

   The Integrations tab has these with a **Copy** button, using your port.

The agent then gets the same tools as the built-in one (except `run_command` and `todowrite`, which it has its own versions of), plus `take_screenshot`. A status line in the dock shows which agent is connected and what it did last; its changes get the same **Review / Undo** row.

The server listens on `127.0.0.1` only and refuses requests from web pages. On a computer shared with other people, turn on **Require a token** so their programs can't use it either; the URLs above then end in `?token=…` (copy them from the Integrations tab). Tool calls from external agents don't go through Ask mode: use your agent's own approval settings. Before an external agent changes a file, AI Copilot saves your open scripts and scenes, so **Undo** can't lose your own edits. If you have several projects open at once, give each one its own port.

## Troubleshooting

**The agent answers once and then stops / doesn't change anything.**
Update to 1.1 or later: earlier versions could get stuck after the first reply with some providers. If it still happens:
- Make sure the model supports tool calling. **Settings → Test connection** tells you.
- With **Ollama / LM Studio**, the default context length is often too small. The agent's instructions and tools get cut off, and the model "forgets" how to act. Raise it to at least 16k–32k (Ollama: `OLLAMA_CONTEXT_LENGTH=32768`; LM Studio: *Context Length* when loading the model). AI Copilot shows a warning when it detects this.
- Small models (under ~7B) often struggle with agent work. Try a larger or coding-tuned model.

**"Invalid API key" / 401.** The key doesn't match the selected provider. Re-paste it in Settings and press **Test connection**.

**"Rate limited" / 429 or "out of credits".** AI Copilot retries rate limits automatically. Credit and billing problems have to be fixed on the provider's site.

**Errors, but not sure why.** Each error card has **Retry**, and **View log** where it helps. Logs are in the project's user data folder (`user://ai_copilot/`); **⋮ → Open log folder** opens it. Turn on **Settings → Advanced → Verbose logging** for more detail. API keys are always redacted in logs.

Still stuck? [Open an issue](https://github.com/unxsist/godot-ai-chat/issues) with your Godot version, provider, model and the log file (**⋮ → Report a problem**).

## Settings and privacy

- Settings are stored once for all projects, in Godot's editor config folder (`ai_copilot/settings.cfg`), **not** in your project. So your API key never ends up in version control. The key is obfuscated on disk, not encrypted.
- The plugin talks directly to the provider you choose. There is no server in between and no telemetry. What the agent reads from your project (files, scene trees, errors) is sent to that provider as part of the conversation. With Ollama or LM Studio, everything stays on your machine.
- Chats are saved per project in `user://ai_copilot/chats/`, and the file versions needed for **Undo** in `user://ai_copilot/checkpoints/` (the last 60 requests).
- The MCP server is off by default. When it's on, it only accepts connections from your own computer.

## Extending it

Other editor plugins can give the agent extra tools:

```gdscript
@tool
extends EditorPlugin

func _enter_tree() -> void:
    var api = Engine.get_meta("AiCopilotAPI", null)
    if api == null:
        return
    api.register_tool(
        "count_enemies",
        "Count the enemy nodes in the open scene.",
        {"type": "object", "properties": {}},
        func(call, args):
            var root := EditorInterface.get_edited_scene_root()
            var n := root.get_tree().get_nodes_in_group("enemies").size() if root else 0
            return "There are %d enemies." % n,
        false  # false = only reads (also offered in Plan mode); true = changes things, needs approval in Ask mode
    )
```

A tool callable receives `(call, args: Dictionary)` and returns a `String` or an `AiCopilotLLMTypes.ToolResult`. It may use `await`. Changes a custom tool makes aren't recorded for **Undo**.

## Contributing

Issues and pull requests are welcome. The plugin is 100% GDScript with no dependencies: clone the repo into a project's `addons/` folder, enable the plugin, and hack away. See [`addons/ai_copilot/tests/`](addons/ai_copilot/tests/) for the manual test checklist.

## License

[MIT](LICENSE)
