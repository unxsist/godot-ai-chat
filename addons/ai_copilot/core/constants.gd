@tool
class_name AiCopilotConst

const PLUGIN_NAME := "AI Copilot"
const PLUGIN_VERSION := "1.1.0"
const PLUGIN_DIR := "res://addons/ai_copilot/"
const REPO_URL := "https://github.com/unxsist/godot-ai-chat"
const ISSUES_URL := "https://github.com/unxsist/godot-ai-chat/issues"

# Per-project data (chat history, logs) lives in the project's user:// dir.
const USER_DIR := "user://ai_copilot/"
const SESSION_FILE := "user://ai_copilot/session.json"
const LOG_DIR := "user://ai_copilot/"
# Legacy per-project settings (<= 1.0.x). Settings are now global (editor config
# dir) so you only set your provider/key once for all projects; these paths are
# read once for migration.
const SETTINGS_FILE := "user://ai_copilot/settings.cfg"
const SALT_FILE := "user://ai_copilot/.salt"

# Legacy (pre-provider) defaults, kept for settings migration.
const DEFAULT_ENDPOINT := "https://api.fireworks.ai/inference/v1"
const CHAT_COMPLETIONS_PATH := "/chat/completions"

# Hidden safety cap on the agentic loop. The loop normally ends when the model
# returns a text-only response (no tool calls); this only prevents runaway loops.
const SAFETY_STEP_CAP := 60
const MAX_STEPS_PROMPT := "You have reached the maximum number of tool-call steps for this task. Do NOT call any more tools. Reply with text only: briefly summarize what you accomplished and list anything still remaining."
const COMPACT_THRESHOLD_DEFAULT := 0.75
const LARGE_FILE_BYTES := 200 * 1024
const PATH_SANDOX_ROOT := "res://"
const SELF_BLOCK_PATH_PREFIX := "res://addons/ai_copilot/"

# Network timeouts (seconds).
const CONNECT_TIMEOUT_S := 20.0
# Reasoning models can think silently for minutes before the first byte.
const FIRST_BYTE_TIMEOUT_S := 300.0
# Once a stream is flowing, a gap this long means the connection is dead.
const STREAM_IDLE_TIMEOUT_S := 120.0
const HTTP_TIMEOUT_MS := 300_000

# Automatic retries for transient failures (429 / 5xx / network).
const MAX_RETRIES := 3

# Tool results larger than this are truncated before being sent to the model.
const MAX_TOOL_RESULT_CHARS := 40_000

const BANNED_SHELL_PATTERNS := [
	"rm -rf /",
	"rm -rf ~",
	"rm -rf /*",
	"rm -rf ~/*",
	":(){:|:&};:",
	"mkfs",
	"dd if=/dev/zero",
	"shutdown",
	"halt -p",
	"format c:",
	"rd /s /q c:\\",
	"remove-item -recurse -force c:\\",
]
