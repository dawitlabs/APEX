#!/usr/bin/env python3
"""Drives an APEX MCP server over stdio and checks the wire behaviour.

This is APEX's own client. It is deliberately not the whole of the integration
evidence: a self-authored fixture proves the server does what its author
expected, which is a different claim from interoperability. Run
`claude mcp list` against the same command for that, and say which client
produced which result.

What it checks, each independently reported:

  startup                  the process starts and answers
  protocol negotiation     a supported revision is echoed; an unsupported one
                           is answered with the server's own, per the spec
  pre-initialize refusal   tools/call before initialize is refused
  tool discovery           tools/list returns schemas
  valid call               a tool returns content and structuredContent
  invalid params           a missing required argument is a tool error, not a crash
  unknown tool             a JSON-RPC error, not a result
  unknown method           method-not-found
  malformed JSON           a parse error, and the stream survives it
  oversized message        refused by byte count
  unauthorized path        a path outside the root is refused, with a reason
  stdout purity            every line on standard output is one JSON-RPC message
  shutdown                 closing standard input ends the process

Usage:
  scripts/mcp-conformance.py -- <command to start the server> [args...]
  scripts/mcp-conformance.py --json -- ./scripts/apex-mcp.sh
"""

import json
import os
import subprocess
import sys
import time

REVISION = "2025-11-25"


class Client:
    def __init__(self, command):
        self.process = subprocess.Popen(
            command,
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=False,
            bufsize=0,
        )
        self.next_id = 0
        self.stdout_lines = []

    def send_raw(self, text):
        self.process.stdin.write(text.encode("utf-8") + b"\n")
        self.process.stdin.flush()

    def send(self, method, params=None, notification=False):
        message = {"jsonrpc": "2.0", "method": method}
        if params is not None:
            message["params"] = params
        if not notification:
            self.next_id += 1
            message["id"] = self.next_id
        self.send_raw(json.dumps(message))
        return None if notification else self.next_id

    def read(self, timeout=120.0):
        """One line of standard output, parsed. Raises on timeout or exit."""
        deadline = time.monotonic() + timeout
        while True:
            line = self.process.stdout.readline()
            if line:
                text = line.decode("utf-8").rstrip("\n")
                self.stdout_lines.append(text)
                return json.loads(text)
            if self.process.poll() is not None:
                raise RuntimeError(f"the server exited with {self.process.returncode}")
            if time.monotonic() > deadline:
                raise RuntimeError("timed out waiting for a response")

    def close(self):
        self.process.stdin.close()
        try:
            self.process.wait(timeout=60)
        except subprocess.TimeoutExpired:
            self.process.kill()
            return None
        return self.process.returncode


def main():
    argv = sys.argv[1:]
    as_json = "--json" in argv
    if "--" not in argv:
        print(__doc__)
        return 2
    command = argv[argv.index("--") + 1 :]
    if not command:
        print("no server command given", file=sys.stderr)
        return 2

    results = []

    def record(name, passed, detail):
        results.append({"check": name, "passed": bool(passed), "detail": str(detail)})

    started = time.monotonic()
    client = Client(command)
    record("startup", True, f"started {command[0]}")

    # A request before initialize must be refused.
    client.send("tools/call", {"name": "apex_capabilities", "arguments": {}})
    answer = client.read()
    record(
        "pre-initialize refusal",
        "error" in answer and answer["error"]["code"] == -32600,
        answer.get("error", answer),
    )

    # Negotiation with a revision the server does not speak: the specification
    # requires it to answer with one it does, not to error.
    client.send("initialize", {
        "protocolVersion": "1999-01-01",
        "capabilities": {},
        "clientInfo": {"name": "apex-conformance", "version": "1"},
    })
    answer = client.read()
    negotiated = answer.get("result", {}).get("protocolVersion")
    record(
        "protocol negotiation",
        negotiated == REVISION,
        f"asked 1999-01-01, answered {negotiated}",
    )
    record(
        "server info",
        answer.get("result", {}).get("serverInfo", {}).get("name") == "apex",
        answer.get("result", {}).get("serverInfo"),
    )
    record(
        "instructions present",
        bool(answer.get("result", {}).get("instructions")),
        f"{len(answer.get('result', {}).get('instructions', ''))} characters",
    )

    # A second initialize is an error.
    client.send("initialize", {"protocolVersion": REVISION, "capabilities": {}, "clientInfo": {"name": "x", "version": "1"}})
    answer = client.read()
    record("double initialize refused", "error" in answer, answer.get("error", answer))

    client.send("notifications/initialized", notification=True)

    client.send("ping")
    answer = client.read()
    record("ping", answer.get("result") == {}, answer)

    discovery_started = time.monotonic()
    client.send("tools/list")
    answer = client.read()
    discovery_ms = (time.monotonic() - discovery_started) * 1000
    tools = answer.get("result", {}).get("tools", [])
    schemas_ok = all(
        isinstance(tool.get("inputSchema"), dict) and tool["inputSchema"].get("type") == "object"
        and tool.get("name") and tool.get("description")
        for tool in tools
    )
    record("tool discovery", len(tools) > 0 and schemas_ok, f"{len(tools)} tools, every schema an object")
    record("discovery latency", True, f"{discovery_ms:.1f} ms")

    call_started = time.monotonic()
    client.send("tools/call", {"name": "apex_capabilities", "arguments": {}})
    answer = client.read()
    call_ms = (time.monotonic() - call_started) * 1000
    result = answer.get("result", {})
    record(
        "valid tool call",
        result.get("isError") is False
        and isinstance(result.get("structuredContent"), dict)
        and result["content"][0]["type"] == "text",
        f"{call_ms:.1f} ms, execution allowed = {result.get('structuredContent', {}).get('executionAllowed')}",
    )
    record(
        "execution refused",
        result.get("structuredContent", {}).get("executionAllowed") is False,
        "the server reports that it cannot execute anything",
    )

    # An unknown argument value is a tool error, not a transport error.
    client.send("tools/call", {"name": "apex_explain_rule", "arguments": {}})
    answer = client.read()
    record(
        "missing required argument",
        answer.get("result", {}).get("isError") is True,
        answer.get("result", {}).get("content", [{}])[0].get("text"),
    )

    client.send("tools/call", {"name": "no_such_tool", "arguments": {}})
    answer = client.read()
    record("unknown tool", answer.get("error", {}).get("code") == -32602, answer.get("error"))

    client.send("resources/list")
    answer = client.read()
    record("unknown method", answer.get("error", {}).get("code") == -32601, answer.get("error"))

    client.send_raw("{not json")
    answer = client.read()
    record("malformed JSON", answer.get("error", {}).get("code") == -32700, answer.get("error"))

    client.send_raw(json.dumps({"jsonrpc": "1.0", "id": 99, "method": "ping"}))
    answer = client.read()
    record("wrong jsonrpc version", answer.get("error", {}).get("code") == -32600, answer.get("error"))

    # The stream must survive both: this request comes after them.
    client.send("ping")
    answer = client.read()
    record("stream survives bad input", answer.get("result") == {}, answer)

    oversized = json.dumps({
        "jsonrpc": "2.0", "id": 500, "method": "tools/call",
        "params": {"name": "apex_project_inventory", "arguments": {"pad": "A" * (1 << 21)}},
    })
    client.send_raw(oversized)
    answer = client.read()
    record(
        "oversized message refused",
        answer.get("error", {}).get("code") == -32600 and "bytes" in answer["error"]["message"],
        f"{len(oversized)} bytes: {answer.get('error', {}).get('message')}",
    )

    client.send("ping")
    answer = client.read()
    record("stream survives oversized message", answer.get("result") == {}, answer)

    # Path confinement, through the one tool that takes a path.
    for requested, reason in [
        ("/etc/passwd", "outside_root"),
        ("../../../etc/passwd", "parent_traversal"),
        (".apex/../../etc/passwd", "parent_traversal"),
        ("/etc/passwd.json", "outside_root"),
        ("../outside.json", "parent_traversal"),
        ("Package.swift", "not under .apex/"),
        ("Sources/ApexCore/Apex.swift", "not under .apex/"),
        (".apex/config.json/../../Package.swift", "parent_traversal"),
    ]:
        client.send("tools/call", {"name": "apex_read_evidence", "arguments": {"path": requested}})
        answer = client.read()
        result = answer.get("result", {})
        refused = result.get("isError") is True
        structured = result.get("structuredContent", {})
        detail = structured.get("reason") or structured.get("summary") or result
        record(f"refuses path {requested!r}", refused, detail)

    # And the allowed case still works, so the refusals are not a tool that
    # never works.
    client.send("tools/call", {"name": "apex_read_evidence", "arguments": {"path": ".apex/config.json"}})
    answer = client.read()
    result = answer.get("result", {})
    record(
        "reads an allowed evidence document",
        result.get("isError") is False and "document" in result.get("structuredContent", {}),
        result.get("content", [{}])[0].get("text"),
    )

    # Several requests in flight, answered in order.
    ids = [client.send("ping") for _ in range(5)]
    answered = [client.read()["id"] for _ in ids]
    record("multiple requests", answered == ids, f"{answered} answered in order")

    purity = all(line.startswith("{") and json.loads(line).get("jsonrpc") == "2.0" for line in client.stdout_lines)
    record("stdout purity", purity, f"{len(client.stdout_lines)} lines, every one a JSON-RPC message")

    code = client.close()
    record("clean shutdown", code == 0, f"exit code {code}")

    stderr = client.process.stderr.read().decode("utf-8", "replace")
    record("diagnostics on stderr", "apex mcp:" in stderr, f"{len(stderr)} bytes on standard error")

    elapsed = time.monotonic() - started
    failed = [entry for entry in results if not entry["passed"]]
    report = {"command": command, "checks": results, "failed": len(failed), "elapsedSeconds": round(elapsed, 2)}

    if as_json:
        print(json.dumps(report, indent=2, sort_keys=True))
    else:
        print(f"APEX MCP conformance — {' '.join(command)}")
        print("")
        for entry in results:
            mark = "ok  " if entry["passed"] else "FAIL"
            print(f"  {mark} {entry['check']:<44} {entry['detail']}")
        print("")
        print(f"  {len(results) - len(failed)} of {len(results)} checks passed in {elapsed:.1f}s")
        print("")
        print("  This is APEX's own client. It establishes that the server behaves as")
        print("  its author expected, which is not the same as interoperability with")
        print("  an independent client.")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
