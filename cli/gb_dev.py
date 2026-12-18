#!/usr/bin/env python3
"""Dependency-free client for the Settled Shores developer bridge.

The game listens on 127.0.0.1 only, and only after a developer explicitly starts
the bridge. Every request carries the session token minted at start-up, which is
written to the ignored `godot/.godot/dev_bridge_token` file. Commands are an
allowlist of the in-game developer console commands; there is no shell, no
GDScript evaluation and no arbitrary file access.

Usage
-----
    godot --path godot -- --dev-bridge            # start the game with the bridge

    python3 cli/gb_dev.py ping
    python3 cli/gb_dev.py npcs
    python3 cli/gb_dev.py spectate vlg_1
    python3 cli/gb_dev.py control vlg_1 on
    python3 cli/gb_dev.py action vlg_1 gather wood 2
    python3 cli/gb_dev.py wait vlg_1 --timeout 120
    python3 cli/gb_dev.py status vlg_1
    python3 cli/gb_dev.py screenshot
    python3 cli/gb_dev.py spectate off

Every command prints one JSON object on stdout so an agent can parse it
directly. Failures print a JSON object on stdout as well and exit with code 1.
"""

from __future__ import annotations

import argparse
import json
import os
import socket
import sys
import time

REPO_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TOKEN_FILE = os.path.join(REPO_ROOT, "godot", ".godot", "dev_bridge_token")
DEFAULT_HOST = "127.0.0.1"
DEFAULT_PORT = 9080
MAX_RESPONSE_BYTES = 1 << 20


class BridgeError(RuntimeError):
    """A transport-level failure: no server, refused connection, bad reply."""


class Bridge:
    """One TCP connection speaking newline-delimited JSON."""

    def __init__(self, host: str, port: int, token: str, timeout: float = 10.0) -> None:
        self.host = host
        self.port = port
        self.token = token
        self.timeout = timeout
        self._socket: socket.socket | None = None
        self._buffer = b""

    def __enter__(self) -> "Bridge":
        self.connect()
        return self

    def __exit__(self, *_exc: object) -> None:
        self.close()

    def connect(self) -> None:
        if self._socket is not None:
            return
        try:
            self._socket = socket.create_connection((self.host, self.port), timeout=self.timeout)
        except OSError as error:
            raise BridgeError(
                f"could not reach the developer bridge at {self.host}:{self.port} ({error}). "
                "Start the game with --dev-bridge, or run `dev_bridge on` in the console."
            ) from error
        self._socket.settimeout(self.timeout)

    def close(self) -> None:
        if self._socket is not None:
            try:
                self._socket.close()
            finally:
                self._socket = None
                self._buffer = b""

    def send(self, payload: dict) -> dict:
        self.connect()
        assert self._socket is not None
        message = dict(payload)
        message["token"] = self.token
        data = (json.dumps(message) + "\n").encode("utf-8")
        try:
            self._socket.sendall(data)
            line = self._read_line()
        except OSError as error:
            self.close()
            raise BridgeError(f"the developer bridge dropped the connection ({error}).") from error
        try:
            response = json.loads(line)
        except json.JSONDecodeError as error:
            raise BridgeError(f"the developer bridge returned invalid JSON: {line[:200]!r}") from error
        if not isinstance(response, dict):
            raise BridgeError("the developer bridge returned a non-object reply.")
        return response

    def _read_line(self) -> str:
        assert self._socket is not None
        while b"\n" not in self._buffer:
            chunk = self._socket.recv(4096)
            if not chunk:
                raise BridgeError("the developer bridge closed the connection without replying.")
            self._buffer += chunk
            if len(self._buffer) > MAX_RESPONSE_BYTES:
                raise BridgeError("the developer bridge reply exceeded the size limit.")
        line, self._buffer = self._buffer.split(b"\n", 1)
        return line.decode("utf-8", errors="replace")


def read_token(explicit: str | None) -> str:
    if explicit:
        return explicit.strip()
    if os.path.exists(TOKEN_FILE):
        with open(TOKEN_FILE, encoding="utf-8") as handle:
            token = handle.read().strip()
        if token:
            return token
    raise BridgeError(
        f"no token found. Pass --token or start the bridge (it writes {TOKEN_FILE})."
    )


def run_command(bridge: Bridge, line: str) -> dict:
    return bridge.send({"command": line, "request_id": f"cli-{int(time.time() * 1000)}"})


def wait_for_task(
    bridge: Bridge,
    npc_id: str,
    timeout: float,
    poll: float = 0.4,
) -> dict:
    """Polls npc_status until the villager is idle or the bounded timeout ends."""
    deadline = time.monotonic() + max(0.1, timeout)
    last: dict = {}
    while time.monotonic() < deadline:
        reply = run_command(bridge, f"npc_status {npc_id}")
        last = reply
        if not reply.get("ok"):
            return reply
        npc = (reply.get("data") or {}).get("npc") or {}
        if not npc:
            return reply
        if not npc.get("busy"):
            return {
                "ok": True,
                "error": "",
                "timed_out": False,
                "npc_id": npc_id,
                "state": npc.get("state", ""),
                "last_result": npc.get("last_result", {}),
                "position": npc.get("position", []),
            }
        if npc.get("task_status") == "failed":
            return {
                "ok": False,
                "error": str(npc.get("last_failure") or "task failed"),
                "timed_out": False,
                "npc_id": npc_id,
                "last_result": npc.get("last_result", {}),
            }
        time.sleep(poll)
    return {
        "ok": False,
        "error": f"timed out after {timeout:.0f}s waiting for {npc_id}; the task is still running.",
        "timed_out": True,
        "npc_id": npc_id,
        "last_reply": last,
    }


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="gb_dev.py",
        description="Query and drive a running Settled Shores instance through its local bridge.",
    )
    parser.add_argument("--host", default=DEFAULT_HOST)
    parser.add_argument("--port", type=int, default=DEFAULT_PORT)
    parser.add_argument("--token", default=None, help="Session token (default: read godot/.godot/dev_bridge_token)")
    parser.add_argument("--timeout", type=float, default=10.0, help="Socket timeout in seconds")
    parser.add_argument("--compact", action="store_true", help="Print compact JSON")

    commands = parser.add_subparsers(dest="command", required=True)

    commands.add_parser("ping", help="Check that the bridge is reachable")
    commands.add_parser("info", help="Bridge and game status")
    commands.add_parser("npcs", help="List villagers with IDs and state")
    commands.add_parser("actions", help="List the actions npc_action accepts")

    commands.add_parser("crops", help="List crops, planting materials and yields")
    commands.add_parser("farm-stats", help="Inspect plot totals and active farming tasks")
    plot = commands.add_parser("farm-info", help="Inspect one soil or crop cell")
    plot.add_argument("coordinates", nargs=3, type=int, metavar="XYZ")
    speed = commands.add_parser("speed", help="Set or inspect simulation observation speed")
    speed.add_argument("value", nargs="?", default="status", choices=["status", "reset", "1", "2", "4", "8", "16"])
    advance = commands.add_parser("advance", help="Advance calendar and crop growth, e.g. 6h or 3d")
    advance.add_argument("duration")

    spectate = commands.add_parser("spectate", help="Follow a villager, or 'off'")
    spectate.add_argument("npc_id")

    orbit = commands.add_parser("orbit", help="Aim the spectator camera")
    orbit.add_argument("yaw", type=float)
    orbit.add_argument("pitch", type=float)
    orbit.add_argument("distance", type=float, nargs="?", default=None)

    status = commands.add_parser("status", help="Inspect one villager")
    status.add_argument("npc_id")

    control = commands.add_parser("control", help="Take or release manual control")
    control.add_argument("npc_id")
    control.add_argument("mode", choices=["on", "off"])

    action = commands.add_parser("action", help="Dispatch an action to a villager")
    action.add_argument("npc_id")
    action.add_argument("action_name")
    action.add_argument("arguments", nargs="*")

    cancel = commands.add_parser("cancel", help="Cancel a villager's current action")
    cancel.add_argument("npc_id")

    wait = commands.add_parser("wait", help="Wait for a villager's current action to finish")
    wait.add_argument("npc_id")
    wait.add_argument("--timeout", type=float, default=120.0, help="Bounded wait in seconds (max 600)")
    wait.add_argument("--poll", type=float, default=0.4)

    shot = commands.add_parser("screenshot", help="Capture the active camera into godot/.godot/dev_screenshots")
    shot.add_argument("path", nargs="?", default="")

    raw = commands.add_parser("cmd", help="Run one allowlisted developer console command")
    raw.add_argument("line")

    return parser


def dispatch(bridge: Bridge, args: argparse.Namespace) -> dict:
    name = args.command
    if name == "ping":
        return bridge.send({"op": "ping"})
    if name == "info":
        return bridge.send({"op": "status"})
    if name == "npcs":
        return run_command(bridge, "npc_list")
    if name == "actions":
        return run_command(bridge, "npc_actions")
    if name == "crops":
        return run_command(bridge, "crop_list")
    if name == "farm-stats":
        return run_command(bridge, "farm_stats")
    if name == "farm-info":
        return run_command(bridge, "farm_info " + " ".join(map(str, args.coordinates)))
    if name == "speed":
        return run_command(bridge, f"sim_speed {args.value}")
    if name == "advance":
        return run_command(bridge, f"time_advance {args.duration}")
    if name == "spectate":
        return run_command(bridge, f"spectate {args.npc_id}")
    if name == "orbit":
        line = f"spectate_orbit {args.yaw} {args.pitch}"
        if args.distance is not None:
            line += f" {args.distance}"
        return run_command(bridge, line)
    if name == "status":
        return run_command(bridge, f"npc_status {args.npc_id}")
    if name == "control":
        return run_command(bridge, f"npc_control {args.npc_id} {args.mode}")
    if name == "action":
        parts = [args.npc_id, args.action_name, *args.arguments]
        return run_command(bridge, "npc_action " + " ".join(parts))
    if name == "cancel":
        return run_command(bridge, f"npc_cancel {args.npc_id}")
    if name == "wait":
        timeout = min(max(args.timeout, 0.5), 600.0)
        return wait_for_task(bridge, args.npc_id, timeout, max(args.poll, 0.1))
    if name == "screenshot":
        payload = {"op": "screenshot"}
        if args.path:
            payload["path"] = args.path
        return bridge.send(payload)
    if name == "cmd":
        return run_command(bridge, args.line)
    return {"ok": False, "error": f"unsupported command {name}"}


def main(argv: list[str] | None = None) -> int:
    args = build_parser().parse_args(argv)
    try:
        token = read_token(args.token)
        with Bridge(args.host, args.port, token, args.timeout) as bridge:
            reply = dispatch(bridge, args)
    except BridgeError as error:
        print(json.dumps({"ok": False, "error": str(error)}))
        return 1
    print(json.dumps(reply, indent=None if args.compact else 2, sort_keys=True))
    return 0 if reply.get("ok") else 1


if __name__ == "__main__":
    sys.exit(main())
