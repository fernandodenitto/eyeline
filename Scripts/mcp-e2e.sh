#!/bin/bash
# End-to-end check of the MCP server against the running app.
#
# Pipes real JSON-RPC into eyeline-mcp (which launches Eyeline if it is not running) and
# checks that the app reacted: the sample opens, playback starts, a seek lands on a cue,
# temporary text replaces the script, and write_script is refused while the setting is off.
#
#   ./Scripts/mcp-e2e.sh                # uses build/Eyeline.app
#   ./Scripts/mcp-e2e.sh /Applications/Eyeline.app
#
# It changes what the running app shows (script, position, speed set to 150 wpm, countdown
# off, pacing set to Timed); it writes no script files and never opens the microphone.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="${1:-$ROOT/build/Eyeline.app}"
MCP="$APP/Contents/MacOS/eyeline-mcp"
[ -x "$MCP" ] || { echo "eyeline-mcp not found in $APP — run Scripts/build-app.sh first" >&2; exit 2; }

OUT="$(mktemp -t eyeline-mcp-e2e)"
trap 'rm -f "$OUT"' EXIT

call() { # id, tool, arguments JSON
    printf '{"jsonrpc":"2.0","id":%s,"method":"tools/call","params":{"name":"%s","arguments":%s}}\n' "$1" "$2" "$3"
}

# A first call so the app is up before the timed part (eyeline-mcp starts it if needed).
call 0 get_state '{}' | "$MCP" > /dev/null || { echo "could not reach Eyeline" >&2; exit 2; }

{
    echo '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"mcp-e2e","version":"1"}}}'
    echo '{"jsonrpc":"2.0","method":"notifications/initialized"}'
    echo '{"jsonrpc":"2.0","id":2,"method":"tools/list"}'
    call 3 open_sample '{}'
    # Timed pacing first: in a voice mode play would open the microphone and wait for speech.
    call 4 set_options '{"countdown_seconds":0,"pause_at_cues":false,"pacing_mode":"timed"}'
    call 5 set_speed '{"wpm":150}'
    call 6 play '{}'
    sleep 2
    call 7 get_state '{}'
    call 8 seek '{"slide":2}'
    call 9 get_state '{}'
    call 10 pause '{}'
    call 11 load_text '{"title":"E2E check","markdown":"**[Slide 1 — Temporary]**\n\nThis text came from an agent and was never written to disk."}'
    call 12 get_script '{}'
    call 13 write_script '{"markdown":"must be refused"}'
    call 14 seek '{"slide":99}'
    call 15 open_sample '{}'
    call 16 get_state '{}'
    # Only "timed" is ever set, so the check never opens the microphone or raises a
    # permission prompt. The voice modes need a person at the Mac.
    call 17 set_options '{"pacing_mode":"timed","voice_sensitivity":0.5}'
    call 18 set_options '{"pacing_mode":"shouting"}'
    call 19 set_options '{"microphone":"No Such Microphone 0000"}'
    call 20 get_state '{}'
} | "$MCP" > "$OUT"

python3 - "$OUT" <<'PY'
import json, sys

replies = {}
for line in open(sys.argv[1]):
    line = line.strip()
    if not line:
        continue
    message = json.loads(line)          # every stdout line must be JSON-RPC
    assert message.get("jsonrpc") == "2.0", line
    replies[message["id"]] = message

failures = []
def check(name, condition, detail=""):
    print(("  ok    " if condition else "  FAIL  ") + name + (f"  ({detail})" if detail and not condition else ""))
    if not condition:
        failures.append(name)

def result(i):
    return replies[i]["result"]

def data(i):
    return result(i).get("structuredContent", {})

check("initialize negotiates 2025-06-18", result(1).get("protocolVersion") == "2025-06-18")
tools = [t["name"] for t in result(2)["tools"]]
check(f"tools/list returns the catalogue ({len(tools)} tools)", len(tools) >= 30 and "write_script" in tools)
check("open_sample opens the sample", not result(3).get("isError") and data(3).get("script", {}).get("source") == "sample", json.dumps(data(3))[:200])
check("set_speed sets 150 wpm", data(5).get("playback", {}).get("wpm") == 150, json.dumps(data(5))[:200])
check("play starts playback", not result(6).get("isError"))
state = data(7)
check("app reports playing after 2 s", state.get("playback", {}).get("playing") is True, json.dumps(state.get("playback"))[:200])
check("reading position moved", state.get("playback", {}).get("position", {}).get("word_units", 0) > 1, json.dumps(state.get("playback"))[:200])
check("seek to slide 2 succeeds", not result(8).get("isError"), json.dumps(result(8))[:200])
cue = data(9).get("playback", {}).get("current_cue") or {}
check("current cue is slide 2 after the seek", str(cue.get("slide")) == "2", json.dumps(data(9).get("playback"))[:300])
check("pause stops playback", data(10).get("playback", {}).get("playing") is False, json.dumps(data(10))[:200])
check("load_text shows temporary text", data(11).get("script", {}).get("source") == "text", json.dumps(data(11))[:200])
check("get_script returns the loaded text's cue", len(data(12).get("cues", [])) == 1 and data(12).get("script", {}).get("title") == "E2E check", json.dumps(data(12))[:300])
check("write_script is refused while the setting is off", result(13).get("isError") is True, json.dumps(result(13))[:200])
check("seek to a missing slide is a tool error", result(14).get("isError") is True)
check("sample restored, paused", data(16).get("script", {}).get("source") == "sample" and data(16).get("playback", {}).get("playing") is False)
voice = data(17).get("voice", {})
check("set_options reports pacing_mode timed and the sensitivity", voice.get("pacing_mode") == "timed" and voice.get("sensitivity") == 0.5, json.dumps(voice)[:300])
check("an unknown pacing_mode is rejected", "error" in replies[18] or result(18).get("isError") is True, json.dumps(replies[18])[:200])
check("an unknown microphone is a tool error", result(19).get("isError") is True, json.dumps(result(19))[:200])
voice = data(20).get("voice", {})
check("get_state has the voice block (state off while timed, microphones and locales listed)",
      voice.get("state") == "off" and isinstance(voice.get("microphones"), list) and isinstance(voice.get("locales"), list),
      json.dumps(voice)[:300])

print()
if failures:
    print(f"{len(failures)} check(s) failed")
    sys.exit(1)
print("all checks passed")
PY
