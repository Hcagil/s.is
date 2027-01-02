#!/usr/bin/env python3
"""Plants one change at a time in a throwaway copy of the repository and
reruns the check that should notice it. A change counts as caught only when
it applied, compiled, and the check then failed. Prints a table.

Usage: python3 proof/mutate.py [name-filter]   (tools as for proof/check.sh)
"""
import os, re, shutil, subprocess, sys, tempfile, time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ONLY = sys.argv[1] if len(sys.argv) > 1 else None

M = []  # (name, layer, file, old, new, check)


def m(name, layer, path, old, new, check):
    M.append((name, layer, path, old, new, check))


GL = "lib/features/chat/application/group_locker.dart"
OP = "lib/features/chat/application/message_opener.dart"
TL = "lib/features/chat/application/text_locker.dart"
LV = "lib/features/chat/application/locked_votes.dart"
PK = "lib/features/crypto/data/olm_peek.dart"
CF = "rust/src/api/chat_file_crypto.rs"
MG = "rust/src/api/megolm.rs"
CA = "rust/src/c_api.rs"
PLAYED = "test/features/chat/locked_played_server_test.dart"
PEEKT = "test/features/crypto/data/peek_played_server_test.dart"
EXPL = "proof/dart/explore_test.dart"

# Layer 1: the models (a rule left out of the model must break a property)
m("key taken from a phone not its maker", "protocol", "proof/protocol/megolm.pv",
  "    if from = maker then\n", "", ("pv", "megolm", "FULL ROSTER HIST", "ttttff"))
m("group envelope id not checked", "protocol", "proof/protocol/megolm.pv",
  "let (=tGroup, =i, =g, t: bitstring)", "let (=tGroup, i2: bitstring, =g, t: bitstring)",
  ("pv", "megolm", "FULL ROSTER HIST", "ttttff"))
m("private envelope chat not checked", "protocol", "proof/protocol/olm.pv",
  "let (=tText, =i, =ch, body: bitstring) = env in", "let (=tText, =i, ch2: bitstring, body: bitstring) = env in",
  ("pv", "olm", "DIR FULL", "ttttttfff"))
m("file part label not checked", "protocol", "proof/protocol/olm.pv",
  "let small = adec(blob, fk, partSmall) in", "let small = adec(blob, fk, partMain) in",
  ("pv", "olm", "DIR FULL", "ttttttfff"))

# Layer 2: the app's Rust files
m("small part locked under the main label", "rust", CF,
  'ChatFilePart::Small => b"sis-cf1 small",', 'ChatFilePart::Small => b"sis-cf1 main",',
  ("rust", "file_checks"))
m("last chunk not marked as last", "rust", CF,
  "stream.encrypt_last(msg)", "stream.encrypt_next(msg)", ("rust", "file_checks"))
m("group key exported one message later", "rust", MG,
  "self.inner.export_at(index).map", "self.inner.export_at(index + 1).map", ("rust", "megolm_checks"))
m("notification ignores the message id", "rust", CA,
  '== Some(1) && json.get("i").and_then(|i| i.as_str()) == Some(message_id);', '== Some(1);',
  ("rust", "peek_checks"))
m("notification ignores the chat (Rust)", "rust", CA,
  "        Some(g) => g.as_str() == Some(chat),", "        Some(_) => true,",
  ("rust", "peek_checks"))

# Layer 3: the app's Dart decisions
MISPLACED = "test/features/chat/locked_misplaced_copy_test.dart"
m("a copy for another row uses up the message", "dart", OP,
  "            if (env == null) throw const MisplacedPlaintext();", "            if (env == null) return;",
  ("dart", MISPLACED, None))
m("a failure remembered without its sender", "dart", OP,
  "final slot = '${m.conversationId}:${m.id}:${m.senderId}:$hash';", "final slot = '${m.conversationId}:${m.id}:$hash';",
  ("dart", MISPLACED, None))
m("key kept from a phone not its maker (both places that check it)", "dart", GL,
  ["          w.fromUser != w.senderId ||\n", "    if (w.fromUser != w.senderId) return false;\n"], ["", ""],
  ("dart", PLAYED, None))
m("key handed to someone outside the roster", "dart", GL,
  "        roster is! Ok<GroupRoster> ||\n        !roster.value.members.any(",
  "        roster is! Ok<GroupRoster> ||\n        false && !roster.value.members.any(", ("dart", PLAYED, None))
m("a locked group opens a private message", "dart", OP,
  "        if (memory != null &&\n            await _heldFrom(groupHeldSlot(m.conversationId), memory) != null) {",
  "        if (1 == 2 &&\n            await _heldFrom(groupHeldSlot(m.conversationId), memory!) != null) {",
  ("dart", PLAYED, None))
m("opened text kept without its chat", "dart", OP,
  "final slot = '${m.conversationId}:${m.id}:${m.senderId}:$hash';", "final slot = '${m.id}:${m.senderId}:$hash';",
  ("dart", PLAYED, None))
m("a locked chat changes kind", "dart", TL,
  "      if (held.group ? to.group : to.peer != null) {", "      if (to.group || to.peer != null) {", ("dart", PLAYED, None))
m("a locked group counts a ballot over Olm", "dart", LV,
  "    if (await _isGroup(row.conversationId)) return done();", "", ("dart", PLAYED, None))
m("a ballot counted from outside the roster", "dart", LV,
  "      switch (await _isMember(row.conversationId, row.userId)) {",
  "      switch (true as bool?) {", ("dart", PLAYED, None))
m("notification ignores the chat (Dart)", "dart", PK,
  "decodeEnvelope(envelope, messageId, chat: conversationId)", "decodeEnvelope(envelope, messageId)",
  ("dart", PEEKT, None))
m("notification takes a private message in a group", "dart", PK,
  "(olmType == 0 && !rows.isGroup ? senderId : null)", "(olmType == 0 ? senderId : null)",
  ("dart", PEEKT, None))
m("compared keys not held against a new phone", "dart", GL,
  "    final guard = _ref.read(sendGuardProvider);\n    if (guard == null) return const Ok(null);",
  "    final guard = identical(1, 2) ? _ref.read(sendGuardProvider) : null;\n    if (guard == null) return const Ok(null);",
  ("dart", EXPL, "ben compares codes with ana/ana has a new phone/ben sends in g1", "3"))
m("two group sends not taken one at a time", "dart", GL,
  "  }) => _serial(() async {\n    switch (await locks(conversationId)) {",
  "  }) => ((Future<Result<QueuedCiphertext?>> Function() f) => f())(() async {\n    switch (await locks(conversationId)) {",
  ("dart", EXPL, "twice in g1", "1"))
m("a private send does not remember the chat as locked", "dart", TL,
  "      await markPrivate(\n        conversationId,\n        _ref.read(cipherChatMemoryProvider),", "      await markPrivate(\n        conversationId,\n        null,",
  ("dart", EXPL, "ben sends in c1/server lists c1 as the system chat/ben sends in c1", "3"))
m("a group send does not remember the group as locked", "dart", GL,
  "      await markPrivate(\n        conversationId,\n        _ref.read(cipherChatMemoryProvider),", "      await markPrivate(\n        conversationId,\n        null,",
  ("dart", EXPL, "ben sends in g1/server says the group is not locked/ben sends in g1", "3"))
m("a new phone of a compared member not noticed without a session", "dart",
  "lib/features/crypto/data/drift_session_engine.dart",
  "    if (sessions.isNotEmpty || notCompared) {", "    if (sessions.isNotEmpty) {",
  ("dart", EXPL, "ben compares codes with ana/ana has a new phone/ana writes to ben", "3"))
m("session kept for a member who left", "dart", GL,
  "              now.containsKey(e.key) &&\n", "", ("dart", EXPL, "ben sends in g1/server removes ana from the group/ben sends in g1", "3"))
m("a session renewed for every message", "dart", GL,
  "        !renew &&\n        sending != null &&", "        false &&\n        sending != null &&",
  ("dart", EXPL, "twice in g1", "1"))


def run(cmd, cwd, env=None, timeout=900, mem_kb=12000000):
    full = f"ulimit -v {mem_kb}; " + cmd
    try:
        p = subprocess.run(["bash", "-c", full], cwd=cwd, env=env, capture_output=True,
                           text=True, timeout=timeout)
        return p.returncode, p.stdout + p.stderr
    except subprocess.TimeoutExpired:
        return 124, "timeout"


def pv_result(copy, model, switches):
    pv = shutil.which("proverif")
    gen = subprocess.run(["python3", "proof/protocol/gen.py", f"proof/protocol/{model}.pv", *switches.split()],
                         cwd=copy, capture_output=True, text=True)
    f = os.path.join(copy, "m.pv")
    open(f, "w").write(gen.stdout)
    _, out = run(f"timeout 600 {pv} m.pv", copy, mem_kb=6000000)
    got = "".join("t" if l.endswith("is true.") else "f" if l.endswith("is false.") else "?"
                  for l in out.splitlines() if l.startswith("RESULT"))
    return got, out


def main():
    copy = tempfile.mkdtemp(prefix="sis-mutants-", dir=os.environ.get("PROOF_TMP"))
    print(f"copy: {copy}")
    skip = {os.path.join(ROOT, x) for x in ("rust/target", "proof/rust/target", "build", ".git", "proof/local")}
    shutil.copytree(ROOT, copy, dirs_exist_ok=True, symlinks=True,
                    ignore=lambda d, names: [n for n in names if os.path.join(d, n) in skip])
    os.makedirs(os.path.join(copy, "rust"), exist_ok=True)
    # the app's compiled library, unchanged, for the Dart runs
    os.symlink(os.path.join(ROOT, "rust", "target"), os.path.join(copy, "rust", "target"))
    env = dict(os.environ, CARGO_TARGET_DIR=os.path.join(copy, ".mutant-target"))
    rows = []
    try:
        base = [("(no change: " + c[1] + " " + str(c[2:]) + ")", "baseline", c[1], "", "", c)
                for c in dict.fromkeys(x[5] for x in M if not ONLY or ONLY in x[0])]
        for name, layer, path, old, new, check in base + [x for x in M]:
            if layer == "baseline":
                path, old, new = "proof/check.sh", "", ""
            if ONLY and ONLY not in name:
                continue
            f = os.path.join(copy, path)
            src = open(f).read()
            t = time.time()
            olds = old if isinstance(old, list) else [old]
            news = new if isinstance(new, list) else [new]
            if layer != "baseline" and any(src.count(o) != 1 for o in olds):
                rows.append((name, layer, path, "NOT APPLIED", 0))
                continue
            if layer != "baseline":
                changed = src
                for o, n in zip(olds, news):
                    changed = changed.replace(o, n)
                open(f, "w").write(changed)
            try:
                if check[0] == "pv":
                    got, out = pv_result(copy, check[1], check[2])
                    verdict = "caught" if got != check[3] and "?" not in got and got else \
                        ("ERROR" if not got or "?" in got else "missed")
                    detail = f"{check[3]} -> {got}"
                elif check[0] == "rust":
                    code, out = run(f"timeout 1500 nice cargo test --release -j 2 {check[1]}",
                                    os.path.join(copy, "proof/rust"), env=env, mem_kb=8000000)
                    if re.search(r"^error\[E|^error: could not compile", out, re.M):
                        verdict, detail = "COMPILE ERROR", " / ".join(l.strip() for l in out.splitlines() if "Error" in l)[:300]
                    else:
                        failed = re.findall(r"^test (\S+) \.\.\. FAILED", out, re.M)
                        verdict = "caught" if failed else "missed"
                        detail = ", ".join(x.split("::")[-1] for x in failed[:2])
                else:
                    e = dict(env, PROOF_DEPTH=check[3] if len(check) > 3 else "2")
                    if check[2]:
                        e["PROOF_ONLY"] = check[2]
                    code, out = run(f"timeout 900 flutter test --no-pub -j 1 {check[1]}", copy, env=e)
                    if "Compilation failed" in out or re.search(r"^\S+\.dart:\d+:\d+: Error", out, re.M):
                        verdict, detail = "COMPILE ERROR", " / ".join(l.strip() for l in out.splitlines() if "Error" in l)[:300]
                    else:
                        failed = re.findall(r"^\d\d:\d\d \+\d+(?: ~\d+)? -\d+: (.*) \[E\]$", out, re.M)
                        broke = re.findall(r"^  ([a-z].*: .*)$", out, re.M)
                        verdict = "caught" if code != 0 and (failed or broke) else "missed"
                        detail = (broke[:1] or failed[:1] or [""])[0][:90]
            finally:
                open(f, "w").write(src)
            if layer == "baseline":
                verdict = "passes" if verdict == "missed" else "FAILS UNCHANGED"
            rows.append((name, layer, path, verdict, int(time.time() - t), detail))
            print(f"{verdict:14} {name} ({int(time.time() - t)} s) {detail}", flush=True)
    finally:
        shutil.rmtree(copy, ignore_errors=True)
    print("\n| # | planted change | layer | caught by | result |\n|---|---|---|---|---|")
    for i, r in enumerate([r for r in rows if r[1] != "baseline"], 1):
        print(f"| {i} | {r[0]} | {r[1]} | {r[5] if len(r) > 5 else ''} | {r[3]} |")
    base_bad = [r for r in rows if r[1] == "baseline" and r[3] != "passes"]
    planted = [r for r in rows if r[1] != "baseline"]
    caught = sum(1 for r in planted if r[3] == "caught")
    print(f"\n{caught} of {len(planted)} caught; unchanged checks that fail: {len(base_bad)}")
    return 0 if caught == len(planted) and not base_bad else 1


if __name__ == "__main__":
    sys.exit(main())
