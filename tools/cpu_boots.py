#!/usr/bin/env python3
"""Boot one CPU specification many times and count the boots that hang.

Made for .github/workflows/cpu.yml, to find out which QEMU versions and which
features of `-cpu max` stop the Flipper kernel before its first console line
(see the comment in qemu_command() of f1emu). It runs anywhere f1emu does:

    tools/cpu_boots.py run --cpu max,pauth=off --boots 12 --out out
    tools/cpu_boots.py table out
"""

import argparse
import bisect
import importlib.util
import json
import os
import re
import shutil
import statistics
import subprocess
import sys
import tempfile
import time
from importlib.machinery import SourceFileLoader
from pathlib import Path

F1EMU = Path(__file__).resolve().parent.parent / "f1emu"
# f1emu is one file without a suffix; its instance paths, monitor and image
# reader are used here instead of being written a second time.
_loader = SourceFileLoader("f1emu", str(F1EMU))
f1 = importlib.util.module_from_spec(importlib.util.spec_from_loader("f1emu", _loader))
_loader.exec_module(f1)

# What of gdb's long register list says where a stuck kernel stands.
SYSTEM_REGISTERS = re.compile(r"^(VBAR(_EL1)?|ESR_EL1|ELR_EL1|FAR_EL1|SPSR_EL1|TTBR[01]_EL1|TCR_EL1|SCTLR(_EL1)?|"
                              r"ID_AA64(MMFR|ISAR|PFR)\d_EL1|CNTV_C\w+|CNTP_C\w+|CNTKCTL\w*|DAIF|CurrentEL)\s")


def f1emu(*args, timeout=120):
    return subprocess.run([str(F1EMU), *args], capture_output=True, text=True, timeout=timeout)


def kernel_symbols(build, kernel):
    """The text symbols of System.map, sorted, read out of the image."""
    meta = next(b for b in f1.local_builds() if b["name"] == build)
    try:
        with tempfile.TemporaryDirectory(dir=meta["dir"]) as tmp:
            found, = f1.read_from_image(meta, f1.profile_name(meta, f1.DEFAULTS["profile"]), [f"/usr/lib/modules/{kernel}/System.map"], tmp)
            rows = [line.split() for line in found.read_text().splitlines()]
    except f1.Fail as e:
        print(f"no symbols: {e}")
        return []
    return sorted((int(addr, 16), name) for addr, kind, name in rows if kind in "tTwW")


def name_addresses(text, symbols):
    """Append `<function+offset>` to every kernel text address in a register dump.

    The kernel sits at a random address each boot; the exception vector base
    register says where, as it points at `vectors`.
    """
    base = re.search(r"^VBAR(?:_EL1)?\s+(0x[0-9a-f]+)", text, re.M)
    where = {name: addr for addr, name in symbols}
    if not symbols or not base or "vectors" not in where:
        return text
    slide = int(base.group(1), 16) - where["vectors"]
    if slide & 0xffff or not 0 <= slide < 1 << 47:
        return text + f"\nVBAR {base.group(1)} is not the kernel's: it never got as far as its own vectors\n"
    addresses = [addr for addr, _ in symbols]
    start, end = where["_stext"], where.get("_etext", addresses[-1])

    def name(m):
        addr = int(m.group(0), 16) - slide
        if not start <= addr < end:
            return m.group(0)
        at, symbol = symbols[bisect.bisect_right(addresses, addr) - 1]
        return f"{m.group(0)} <{symbol}+{addr - at:#x}>"
    return re.sub(r"\b0x[0-9a-f]{16}\b", name, text) + f"\nkernel slide {slide:#x}\n"


def where_it_hangs(inst, out, n, symbols):
    """Registers of every CPU of a guest that says nothing, three times a second apart, then through gdb."""
    seen = []
    for _ in range(3):
        try:
            dump = inst.hmp("info registers -a")
        except (OSError, f1.Fail) as e:
            dump = f"monitor: {e}"
        seen.append("\n".join(line for line in dump.splitlines() if re.match(r"\s*(CPU#|PC=|X29=|PSTATE=)", line)))
        time.sleep(1)
    text = "\n-- a second later --\n".join(seen)
    gdb = shutil.which("gdb-multiarch") or shutil.which("gdb")
    if gdb:
        port = f1.free_port("127.0.0.1", 12340)
        try:
            inst.hmp(f"gdbserver tcp:127.0.0.1:{port}")
            said = subprocess.run(
                [gdb, "-batch", "-nx", "-ex", "set pagination off", "-ex", f"target remote 127.0.0.1:{port}",
                 "-ex", "info threads",
                 "-ex", "thread apply all -- info registers all",
                 "-ex", "echo -- code, stack and callers --\\n",
                 "-ex", "thread apply all -- x/8i $pc - 16",
                 "-ex", "thread apply all -- x/48gx $sp",
                 "-ex", "thread apply all -- bt 16"],
                capture_output=True, text=True, timeout=120).stdout
            (out / f"hang-{n}-gdb.txt").write_text(said)
            # The full list has thousands of vector registers; keep the telling ones.
            registers, _, rest = said.partition("-- code, stack and callers --")
            kept = [line for line in registers.splitlines()
                    if SYSTEM_REGISTERS.match(line) or re.match(r"(Thread \d|x\d+\s|sp\s|pc\s|cpsr\s)", line)]
            text += "\n-- gdb --\n" + "\n".join(kept) + "\n" + rest
        except (OSError, f1.Fail, subprocess.TimeoutExpired) as e:
            text += f"\ngdb: {e}"
    text = name_addresses(text, symbols)
    (out / f"hang-{n}.txt").write_text(text)
    print(text, flush=True)
    f1emu("screenshot", "-n", inst.name, "--vt", str(out / f"hang-{n}.png"))


def spoken(console):
    """Whether the console holds more than the firmware's screen clearing: the OS has begun to log there."""
    try:
        return bool(re.sub(rb"\x1b\[[0-9;=?]*[a-zA-Z]|\s", b"", console.read_bytes()))
    except OSError:
        return False


def guest_facts(inst):
    said = f1emu("ssh", "-n", inst.name, "--root", "--",
                 "grep -m1 Features /proc/cpuinfo; dmesg | grep -iE 'CPU features|VA_BITS|kaslr|Virtual kernel|"
                 "SVE:|SME:|crng|Booting Linux|smp: Brought|rcu: |alternatives|pgtable|Linux version' | head -70")
    return said.stdout + said.stderr


def cmd_run(a):
    out = Path(a.out)
    out.mkdir(parents=True, exist_ok=True)
    inst = f1.Instance(a.name)
    start = ["start", "-n", a.name, "--ephemeral", "--open", "none", "--no-audio", "--no-sim",
             "--timeout", str(a.timeout), "-c", str(a.cpus), "-m", str(a.memory)]
    if a.build:
        start += ["--build", a.build]
    if a.cpu != "default":
        # QEMU takes the last -cpu it is given, so this overrides f1emu's choice.
        start += ["--qemu-arg=-cpu", f"--qemu-arg={a.cpu}"]
    if a.append:
        start += [f"--append={a.append}"]
    qemu = subprocess.run(["qemu-system-aarch64", "--version"], capture_output=True, text=True).stdout.split("\n")[0]
    result = {"image": a.image, "cpu": a.cpu, "append": a.append, "smp": a.cpus, "timeout": a.timeout,
              "qemu": (re.search(r"version (\S+)", qemu) or [None, "?"])[1],
              "qemu_package": (re.search(r"\((.*?)\)", qemu) or [None, ""])[1], "attempts": []}
    print(f"QEMU {result['qemu']} {result['qemu_package']}, -cpu {a.cpu}, kernel arguments '{a.append}', "
          f"{a.boots} boots of at most {a.timeout}s", flush=True)
    symbols = None
    dumps = facts = 0
    for n in range(1, a.boots + 1):
        f1emu("stop", "-n", a.name, "--force")
        inst.console.unlink(missing_ok=True)
        began = time.monotonic()
        console_at = text_at = None
        log = out / f"start-{n}.log"
        with open(log, "w") as f:
            proc = subprocess.Popen([str(F1EMU), *start], stdin=subprocess.DEVNULL, stdout=f, stderr=subprocess.STDOUT)
            while proc.poll() is None:
                waited = time.monotonic() - began
                if text_at is None and inst.console.exists() and inst.console.stat().st_size:
                    console_at = console_at or round(waited, 1)
                    if spoken(inst.console):
                        text_at = round(waited, 1)
                if text_at is None and waited > a.quiet:
                    break
                time.sleep(0.2)
        said = log.read_text()
        attempt = {"n": n, "console_at": console_at, "text_at": text_at, "took": round(time.monotonic() - began, 1)}
        state = json.loads(inst.state_file.read_text())
        result |= {"build": state["build"], "kernel": state["kernel"]}
        if proc.poll() == 0:
            attempt |= {"result": "ok", "seconds": int(re.search(r"up after (\d+)s", said).group(1))}
            if not facts:
                facts = 1
                (out / "guest.txt").write_text(guest_facts(inst))
        elif not inst.running():
            attempt |= {"result": "error", "said": said[-600:]}
        else:
            # Once the console has spoken the kernel got going, and the OS was only not up in time.
            attempt |= {"result": "late", "console": inst.console.read_text(errors="replace")[-1500:]} \
                if text_at else {"result": "hang"}
            if dumps < a.dumps:
                dumps += 1
                if symbols is None:
                    symbols = kernel_symbols(state["build"], state["kernel"])
                where_it_hangs(inst, out, n, symbols)
        if proc.poll() is None:
            proc.kill()
            proc.wait()
        f1emu("stop", "-n", a.name, "--force")
        result["attempts"].append(attempt)
        print(f"boot {n:2}: {attempt['result']:5} firmware on the console at {console_at}s, the OS at {text_at}s, "
              f"up after {attempt.get('seconds', '-')}s"
              + (f"\n{attempt.get('said') or attempt.get('console')}" if attempt["result"] in ("error", "late") else ""),
              flush=True)
    (out / "result.json").write_text(json.dumps(result, indent=1))
    if (out / "guest.txt").exists():
        print("\nWhat a guest that came up says of its CPU:\n" + (out / "guest.txt").read_text())
    print(table([result]))
    bad = [t for t in result["attempts"] if t["result"] != "ok"]
    if bad and a.strict:
        sys.exit(f"{len(bad)} of {a.boots} boots did not come up")


def table(results):
    def version(r):
        return [int(x) for x in re.findall(r"\d+", r["qemu"])[:3]]

    def median(values):
        values = [v for v in values if v is not None]
        return f"{statistics.median(values):.0f}" if values else "-"
    rows = ["| QEMU | where | -cpu | kernel arguments | boots | hangs | other failures | median s to up | "
            "fastest-slowest | median s to the OS's first console line |", "|---|---|---|---|---|---|---|---|---|---|"]
    for r in sorted(results, key=lambda r: (version(r), r["image"], r["cpu"], r["append"])):
        tries = r["attempts"]
        count = {kind: sum(t["result"] == kind for t in tries) for kind in ("ok", "hang", "late", "error")}
        up = [t["seconds"] for t in tries if t["result"] == "ok"]
        other = ", ".join(f"{count[kind]} {kind}" for kind in ("late", "error") if count[kind]) or "0"
        rows.append(f"| {r['qemu']} | {r['image']} | `{r['cpu']}` | {r['append'] and '`' + r['append'] + '`'} | "
                    f"{len(tries)} | {count['hang']} | {other} | {median(up)} | "
                    f"{f'{min(up)}-{max(up)}' if up else '-'} | {median([t['text_at'] for t in tries])} |")
    return "\n".join(rows)


def cmd_table(a):
    results = [json.loads(p.read_text()) for d in a.dirs for p in sorted(Path(d).rglob("result.json"))]
    if not results:
        sys.exit("no result.json found")
    builds = sorted({f"{r.get('build', '?')} (kernel {r.get('kernel', '?')})" for r in results})
    text = f"Flipper OS build {', '.join(builds)}\n\n{table(results)}\n"
    print(text)
    if os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as f:
            f.write(text)


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="cmd", required=True)
    s = sub.add_parser("run", help="boot one CPU specification several times")
    s.set_defaults(fn=cmd_run)
    s.add_argument("--cpu", default="default", help="QEMU's -cpu; `default` leaves the choice to f1emu")
    s.add_argument("--append", default="", help="extra kernel command line")
    s.add_argument("--boots", type=int, default=12)
    s.add_argument("--timeout", type=int, default=120, help="seconds a boot may take")
    s.add_argument("--quiet", type=int, default=10 ** 6, metavar="SECONDS",
                   help="call it a hang when the OS has logged nothing on the console after this long "
                        "(default: wait for --timeout)")
    s.add_argument("--dumps", type=int, default=2, help="of how many hangs to show the registers")
    s.add_argument("--build", help="build number (default: what f1emu picks)")
    s.add_argument("-c", "--cpus", type=int, default=f1.DEFAULTS["cpus"])
    s.add_argument("-m", "--memory", type=int, default=f1.DEFAULTS["memory"])
    s.add_argument("-n", "--name", default="cpu", help="instance name (default: cpu)")
    s.add_argument("--image", default="host", help="label for the table: where QEMU came from")
    s.add_argument("--strict", action="store_true", help="fail unless every boot came up")
    s.add_argument("--out", default="cpu-boots", help="directory for result.json, logs and register dumps")
    s = sub.add_parser("table", help="one table of all result.json files below the given directories")
    s.set_defaults(fn=cmd_table)
    s.add_argument("dirs", nargs="+")
    a = p.parse_args()
    a.fn(a)


if __name__ == "__main__":
    main()
