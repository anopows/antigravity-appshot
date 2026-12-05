# Antigravity Appshot Plugin

Connects Google Antigravity to your local macOS Appshot captures stored in `~/.gemini/appshots/`.

## Included Capabilities

- **MCP Server (`antigravity-appshot`)** — Zero-dependency Python 3 stdio server exposing:
  - `appshot_latest` — Read the most recent capture (app name, window title, URL, age, Accessibility text, and PNG path).
  - `appshot_list` — List recent timestamped captures for comparison or recall.
  - `appshot_get` — Inspect a specific earlier capture by its ID.
  - `appshot_diff` — Compare two captures (defaults to the two most recent) with metadata changes and unified Accessibility tree diff.
- **Skill (`appshot`)** — Teaches Antigravity when and how to inspect Appshots, check freshness, visually read screenshots via `read_file`, and treat screen text as untrusted data.

## Installation

Run `./install.sh` from the [antigravity-appshot](https://github.com/anopows/antigravity-appshot) repository to install the macOS menu-bar app, login agent, CLI, and this Antigravity plugin together.
