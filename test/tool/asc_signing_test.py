#!/usr/bin/env python3
"""tool/asc_signing.py against a local fake App Store Connect API.

The tool is run as the workflow runs it (a separate python3 process, argv
and environment only); the one change is its API base URL, pointed at a
stdlib HTTP server on 127.0.0.1 that answers like App Store Connect:
JSON:API bodies, 201 on create, 204 on delete, a 404 / 409 / 500 carrying an
`errors` list, and a bundle-id filter that matches partially (the real
`filter[identifier]` also returns ids that merely contain the string).

  token   ES256 JWT: header alg ES256, kid = KEY_ID, typ JWT; claims iss =
          ISSUER_ID, aud appstoreconnect-v1, exp in the future and at most
          20 minutes away; signature verifies with the key's public half
          (raw r||s, 64 bytes, converted from openssl's DER).
  create  looks the bundle id up, creates a DISTRIBUTION certificate from the
          CSR and an IOS_APP_STORE profile tying the exact bundle id to that
          certificate; writes OUT/cert.cer (DER) and
          OUT/profile.mobileprovision; stdout carries only the lines
          SIGNING_CERTIFICATE_ID / SIGNING_PROFILE_ID. A failure after the
          certificate exists still reports its id and exits non-zero. Only the
          iOS signing bootstrap workflow calls it.
  fetch   PROFILE_NAME OUT_DIR: the long-lived identity every run signs with.
          Lists profiles (filter[name], limit 200; the filter matches
          partially), takes the ACTIVE one named exactly PROFILE_NAME, the
          newest by createdDate; then its first DISTRIBUTION certificate (no
          certificateType attribute counts too). Writes OUT/cert.cer and
          OUT/profile.mobileprovision; stdout: the two id lines and nothing
          else but ::warning:: lines. Expired (<= 0 days) certificate or
          profile: exit 1 "the signing <x> expired; rotate it
          (docs/DELIVERY.md)"; under 30 days: "::warning::The iOS signing <x>
          expires in N days; rotate it (docs/DELIVERY.md)". No such profile,
          no distribution certificate, an API error: non-zero. Only GETs.
  delete  CERT_ID PROFILE_ID: the certificate first, then the profile; `-`
          skips one; a failed certificate delete keeps the profile and exits
          1; a failed profile delete exits 1; 404 is fine.
  cleanup [MIN_AGE_HOURS=6]: one-time sweep of the old per-run material:
          only profiles named exactly "sis ci <digits>-<digits>" at least that
          old; per profile, each certificate first (each tried on its own),
          the profile only when all its certificates went; never "sis ci
          distribution", another profile or certificate; 404 is fine; any
          failure exits 1 after trying everything; prints ids and ages, never
          names or content. Ages are checked under TZ=JST-9.
  ensure  [--cert-id CERT_ID] BUNDLE_ID PROFILE_NAME BASE_PROFILE_NAME: the App ID
          (created when missing, exact identifier) and an ACTIVE profile carrying
          group.com.esd.sis; a good one is left alone. Otherwise, only once the App
          ID has APP_GROUPS: the certificate looked up through the base profile
          (or --cert-id) and printed, then the old profile deleted, then one
          create retried once; the created profile must carry the group.
  release is gone: it is a usage error.
  never   prints the private key or the bearer token.

Needs python3 and openssl only.
"""
import atexit
import base64
import datetime
import http.server
import select
import socket
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import threading
import time
import unittest
import urllib.parse

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
TOOL = os.path.join(ROOT, "tool", "asc_signing.py")
KEY_ID, ISSUER = "K3YID", "69a6de7e-issuer-uuid"
BUNDLES = {"BID-WIDGET": "com.esd.sis.widget", "BID-APP": "com.esd.sis", "BID-OTHER": "com.other.app"}
PROFILE_BYTES = b"0\x82\x01\x00fake-cms-" + os.urandom(32)
CONTENT_MARK = base64.b64encode(b"KEYMATERIAL-" + os.urandom(24)).decode()


def sh(*cmd, data=None):
    return subprocess.run(cmd, input=data, capture_output=True, check=True).stdout


def b64url_decode(s):
    return base64.urlsafe_b64decode(s + "=" * (-len(s) % 4))


def der_int(b):
    b = b.lstrip(b"\0") or b"\0"
    if b[0] & 0x80:
        b = b"\0" + b
    return b"\x02" + bytes([len(b)]) + b


def raw_to_der(raw):
    body = der_int(raw[:32]) + der_int(raw[32:])
    return b"\x30" + bytes([len(body)]) + body


def attrs(base, over):
    """base updated from over; a None value drops the attribute."""
    d = dict(base, **(over or {}))
    return {k: v for k, v in d.items() if v is not None}


class Fake(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def reply(self, status, body=None):
        data = b"" if body is None else json.dumps(body).encode()
        self.send_response(status)
        if data:
            self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def error(self, status):
        self.reply(status, {"errors": [{"status": str(status), "code": "ERR%d" % status,
                                        "title": "fake error", "detail": "fake error %d" % status}]})

    def handle_any(self):
        st = self.server.state
        n = int(self.headers.get("Content-Length") or 0)
        raw = self.rfile.read(n) if n else b""
        url = urllib.parse.urlsplit(self.path)
        st["requests"].append({"method": self.command, "path": url.path,
                               "query": urllib.parse.parse_qs(url.query),
                               "headers": {k.lower(): v for k, v in self.headers.items()},
                               "body": json.loads(raw) if raw else None})
        st["requests"][-1]["t"] = time.time()
        key = (self.command, url.path)
        forced = st["fail"].get(key) or st["fail"].get((self.command, url.path.rsplit("/", 1)[0]))
        if not forced and st.get("fail_next", {}).get(key):  # fails this many more times, then answers
            st["fail_next"][key] -= 1
            forced = 500
        if forced == "drop":  # the connection dies mid-request: no status line at all
            self.close_connection = True
            self.connection.shutdown(socket.SHUT_RDWR)
            return
        if forced == "hang":  # an API that is slow to answer
            time.sleep(8)
            forced = None
        if forced:
            return self.error(forced)
        q = urllib.parse.parse_qs(url.query)
        if key == ("GET", "/v1/apps"):
            # Like filter[identifier], filter[bundleId] is treated as matching partially.
            f = q.get("filter[bundleId]", [""])[0]
            data = [{"type": "apps", "id": i, "attributes": {"bundleId": v}} for i, v in st["apps"] if f in v]
            return self.reply(200, {"data": data})
        if key == ("GET", "/v1/builds"):
            states = st["builds"]
            state = states.pop(0) if len(states) > 1 else states[0]
            if (q.get("filter[app]") != ["APP-1"] or q.get("filter[version]") != [st["version"]]) or state is None:
                return self.reply(200, {"data": []})
            return self.reply(200, {"data": [{"type": "builds", "id": "BUILD-1", "attributes": {
                "version": st["version"], "processingState": state}}]})
        if key == ("GET", "/v1/builds/BUILD-1/betaBuildLocalizations"):
            return self.reply(200, {"data": [{"type": "betaBuildLocalizations", "id": i, "attributes": {
                "locale": loc, "whatsNew": "old"}} for i, loc in st["locs"]]})
        if self.command == "PATCH" and url.path.startswith("/v1/betaBuildLocalizations/"):
            lid = url.path.rsplit("/", 1)[1]
            if lid not in dict(st["locs"]):
                return self.error(404)
            return self.reply(200, {"data": {"type": "betaBuildLocalizations", "id": lid}})
        if key == ("POST", "/v1/betaBuildLocalizations"):
            return self.reply(201, {"data": {"type": "betaBuildLocalizations", "id": "L-NEW"}})
        if key == ("GET", "/v1/apps/APP-1/betaGroups"):
            return self.reply(200, {"data": [{"type": "betaGroups", "id": i, "attributes": {
                "name": n, "isInternalGroup": internal}} for i, n, internal in st["groups"]]})
        if self.command == "POST" and re.fullmatch(r"/v1/betaGroups/[^/]+/relationships/builds", url.path):
            gid = url.path.split("/")[3]
            if gid not in [g[0] for g in st["groups"]]:
                return self.error(404)
            if dict((g[0], g[2]) for g in st["groups"])[gid]:
                # Apple refuses manual additions to an internal group (seen on a real run).
                return self.reply(422, {"errors": [{"status": "422", "code": "ENTITY_ERROR",
                                                    "detail": "Builds cannot be assigned to this internal group."}]})
            return self.reply(204)
        m = re.fullmatch(r"/v1/betaGroups/([^/]+)/betaTesters", url.path)
        if self.command == "GET" and m:
            # A group's testers: a page of at most `limit` (default 50), the full count in meta.paging.total.
            if m.group(1) not in [g[0] for g in st["groups"]]:
                return self.error(404)
            ts = st.get("testers", {}).get(m.group(1), [])
            data = [{"type": "betaTesters", "id": "T-%s-%d" % (m.group(1), i), "attributes": {
                "email": e, "firstName": "Q", "lastName": "R", "inviteType": "EMAIL"}} for i, e in enumerate(ts)]
            return self.reply(200, {"data": data[:int(q.get("limit", ["50"])[0])], "links": {"self": self.path},
                                    "meta": {"paging": {"total": len(data), "limit": int(q.get("limit", ["50"])[0])}}})
        if key == ("GET", "/v1/builds/BUILD-1/betaAppReviewSubmission"):
            state = st["review"] if isinstance(st["review"], str) else "WAITING_FOR_REVIEW"
            sub = {"type": "betaAppReviewSubmissions", "id": "SUB-1",
                   "attributes": {"betaReviewState": state}} if st["review"] else None
            return self.reply(200, {"data": sub})
        if key == ("POST", "/v1/betaAppReviewSubmissions"):
            return self.reply(201, {"data": {"type": "betaAppReviewSubmissions", "id": "SUB-2"}})
        bundles = st.get("bundles", BUNDLES)
        if key == ("GET", "/v1/bundleIds"):
            f = urllib.parse.parse_qs(url.query).get("filter[identifier]", [""])[0]
            data = [{"type": "bundleIds", "id": i, "attributes": {"identifier": v, "platform": "IOS"}}
                    for i, v in bundles.items() if f in v]
            body = {"data": data, "links": {"self": self.path}, "meta": {"paging": {"total": len(data)}}}
            if "bundleIdCapabilities" in q.get("include", [""])[0]:
                for d in data:
                    caps = [{"type": "bundleIdCapabilities", "id": "%s_%s" % (d["id"], c)} for c in st["caps"].get(d["id"], [])]
                    d["relationships"] = {"bundleIdCapabilities": {"data": caps}}
                body["included"] = [{"type": "bundleIdCapabilities", "id": "%s_%s" % (d["id"], c),
                                     "attributes": {"capabilityType": c}} for d in data for c in st["caps"].get(d["id"], [])]
            return self.reply(200, body)
        m = re.fullmatch(r"/v1/bundleIds/([^/]+)/bundleIdCapabilities", url.path)
        if self.command == "GET" and m:
            if m.group(1) not in bundles:
                return self.error(404)
            return self.reply(200, {"data": [{"type": "bundleIdCapabilities", "id": "%s_%s" % (m.group(1), c),
                                              "attributes": {"capabilityType": c}} for c in st["caps"].get(m.group(1), [])]})
        if key == ("POST", "/v1/bundleIds"):
            a = (raw and json.loads(raw) or {}).get("data", {}).get("attributes", {})
            if not re.fullmatch(r"[A-Za-z0-9 ]+", a.get("name") or ""):
                # Apple's answer seen on GitHub to the name "SIS com.esd.sis.notify".
                return self.reply(409, {"errors": [{"status": "409", "code": "ENTITY_ERROR.ATTRIBUTE.INVALID",
                                                    "detail": "Please choose a name containing only alphanumeric characters and spaces."}]})
            if a.get("identifier") in bundles.values():
                return self.reply(409, {"errors": [{"status": "409", "code": "ENTITY_ERROR.ATTRIBUTE.INVALID",
                                                    "detail": "An App ID with Identifier is not available."}]})
            bid = "BID-NEW%d" % len(bundles)
            st.setdefault("bundles", dict(BUNDLES))[bid] = a.get("identifier")
            return self.reply(201, {"data": {"type": "bundleIds", "id": bid, "attributes": a}})
        if key == ("POST", "/v1/bundleIdCapabilities"):
            # Enabling a capability: 201 and it is on; already on is Apple's 409.
            d = (raw and json.loads(raw) or {}).get("data", {})
            bid = d.get("relationships", {}).get("bundleId", {}).get("data", {}).get("id")
            cap = d.get("attributes", {}).get("capabilityType")
            if bid not in bundles or not cap:
                return self.error(404 if bid not in bundles else 409)
            if cap in st["caps"].get(bid, []):
                return self.reply(409, {"errors": [{"status": "409", "code": "ENTITY_ERROR.RELATIONSHIP.INVALID",
                                                    "detail": "The capability is already enabled."}]})
            st["caps"].setdefault(bid, []).append(cap)
            return self.reply(201, {"data": {"type": "bundleIdCapabilities", "id": "%s_%s" % (bid, cap),
                                             "attributes": {"capabilityType": cap}}})
        if key == ("POST", "/v1/certificates"):
            return self.reply(201, {"data": {"type": "certificates", "id": "CERT-1", "attributes": {
                "certificateType": "DISTRIBUTION", "name": "Apple Distribution: Şirket",
                "certificateContent": st.get("cert_b64") or base64.b64encode(st["cert_der"]).decode()}}})
        if key == ("POST", "/v1/profiles"):
            return self.reply(201, {"data": {"type": "profiles", "id": "PROF-1", "attributes": {
                "profileType": "IOS_APP_STORE", "uuid": "0F1E2D3C-UUID",
                "profileContent": st.get("prof_b64") or base64.b64encode(PROFILE_BYTES).decode()}}})
        if key == ("GET", "/v1/profiles"):
            # Every profile of the team, ours and others'; filter[name] (if
            # used) matches partially, like the other filters.
            # filter[name] (if used) matches partially and ignores case.
            f = q.get("filter[name]", [""])[0].lower()
            lim = int(q.get("limit", ["20"])[0])
            data = [{"type": "profiles", "id": i, "attributes": attrs({
                "name": n, "createdDate": c, "profileState": "ACTIVE", "profileType": "IOS_APP_STORE",
                "uuid": "UUID-" + i, "profileContent": CONTENT_MARK}, st["pattrs"].get(i))}
                for i, n, c, _ in st["profiles"] if f in n.lower() and "/v1/profiles/" + i not in st["gone"]]
            return self.reply(200, {"data": data[:lim], "links": {"self": self.path}, "meta": {"paging": {"total": len(data)}}})
        m = re.fullmatch(r"/v1/profiles/([^/]+)/certificates", url.path)
        if self.command == "GET" and m:
            certs = {i: cs for i, _, _, cs in st["profiles"]}
            if m.group(1) not in certs:
                return self.error(404)
            return self.reply(200, {"data": [{"type": "certificates", "id": c, "attributes": attrs({
                "certificateType": "DISTRIBUTION", "name": "Apple Distribution: Şirket",
                "certificateContent": CONTENT_MARK}, st["cattrs"].get(c))} for c in certs[m.group(1)]]})
        if self.command == "DELETE" and url.path.rsplit("/", 1)[0] in ("/v1/certificates", "/v1/profiles"):
            if url.path in st["gone"]:  # deleted already: Apple answers 404
                return self.error(404)
            st["gone"].add(url.path)
            return self.reply(204)
        return self.error(404)

    do_GET = do_POST = do_DELETE = do_PATCH = handle_any


class AscSigningTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.mkdtemp()
        # Everything temporary from here on (this process and the programs it starts) lives in cls.tmp.
        old_tempdir, old_env = tempfile.tempdir, os.environ.get("TMPDIR")
        tempfile.tempdir = cls.tmp
        os.environ["TMPDIR"] = cls.tmp

        def remove():
            tempfile.tempdir = old_tempdir
            if old_env is None:
                os.environ.pop("TMPDIR", None)
            else:
                os.environ["TMPDIR"] = old_env
            shutil.rmtree(cls.tmp, ignore_errors=True)

        cls.addClassCleanup(remove)
        atexit.register(shutil.rmtree, cls.tmp, True)  # a run stopped with Ctrl-C
        cls.keys = os.path.join(cls.tmp, "keys")
        os.mkdir(cls.keys)
        cls.p8 = os.path.join(cls.keys, "AuthKey_%s.p8" % KEY_ID)
        sh("openssl", "genpkey", "-algorithm", "EC", "-pkeyopt", "ec_paramgen_curve:P-256", "-out", cls.p8)
        with open(cls.p8) as f:
            cls.key_pem = f.read()
        cls.pub = os.path.join(cls.tmp, "pub.pem")
        sh("openssl", "pkey", "-in", cls.p8, "-pubout", "-out", cls.pub)
        cls.csr = os.path.join(cls.tmp, "csr.pem")
        sh("openssl", "req", "-new", "-newkey", "rsa:2048", "-nodes", "-keyout", os.path.join(cls.tmp, "k.pem"),
           "-out", cls.csr, "-subj", "/CN=sis test run")
        cls.csr_der = sh("openssl", "req", "-in", cls.csr, "-outform", "der")
        ca = os.path.join(cls.tmp, "ca")
        sh("openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-keyout", ca + ".key", "-out", ca + ".pem",
           "-subj", "/CN=Test WWDR", "-days", "2")
        cls.cert_der = sh("openssl", "req", "-x509", "-in", cls.csr, "-CA", ca + ".pem", "-CAkey", ca + ".key",
                          "-days", "1", "-outform", "der")
        cls.srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Fake)
        threading.Thread(target=cls.srv.serve_forever, daemon=True).start()
        cls.api = "http://127.0.0.1:%d/v1" % cls.srv.server_address[1]

    @classmethod
    def tearDownClass(cls):
        cls.srv.shutdown()
        cls.srv.server_close()

    def setUp(self):
        self.srv.state = {"requests": [], "fail": {}, "cert_der": self.cert_der,
                          "apps": [("APP-W", "com.esd.sis.widget"), ("APP-1", "com.esd.sis"), ("APP-X", "com.other.app")],
                          "version": "412", "builds": ["VALID"], "locs": [("L-DE", "de-DE"), ("L-EN", "en-US")],
                          "groups": [("G-INT", "crew", True), ("G-EXT", "crew", False), ("G-OTHER", "other", True),
                                     ("G-OLD", "crew-old", False), ("G-FR", "Friends", False)],
                          "review": False, "profiles": [], "gone": set(), "pattrs": {}, "cattrs": {}, "caps": {}}

    def prog(self, code):
        return ("import sys; sys.path.insert(0, %r); import asc_signing as a; a.API = sys.argv[1]; " % os.path.dirname(TOOL)) + code

    def env(self, **extra):
        return dict(os.environ, API_PRIVATE_KEYS_DIR=self.keys, KEY_ID=KEY_ID, ISSUER_ID=ISSUER, **extra)

    def tool(self, *args, code="a.main(['asc_signing.py'] + sys.argv[2:])", api=None, **extra):
        """Runs the tool in its own process with only API redirected."""
        p = subprocess.run([sys.executable, "-c", self.prog(code), api or self.api, *args], env=self.env(**extra),
                           capture_output=True, text=True, timeout=60)
        self.assertNotIn("PRIVATE KEY", p.stdout + p.stderr, "the key was printed")
        body = "".join(l for l in self.key_pem.splitlines() if "-----" not in l)
        for chunk in (body[i:i + 16] for i in range(0, len(body) - 16, 16)):
            self.assertNotIn(chunk, p.stdout + p.stderr, "part of the key was printed")
        for r in self.srv.state["requests"]:
            tok = r["headers"].get("authorization", "Bearer ?").split(" ", 1)[1]
            self.assertNotIn(tok, p.stdout + p.stderr, "the bearer token was printed")
        return p

    def reqs(self, method=None):
        return [r for r in self.srv.state["requests"] if method in (None, r["method"])]

    def verify_jwt(self, tok):
        h, c, s = tok.split(".")
        for part in (h, c, s):
            self.assertNotIn("=", part, "JWT parts must be unpadded base64url")
        header, claims, sig = json.loads(b64url_decode(h)), json.loads(b64url_decode(c)), b64url_decode(s)
        self.assertEqual(header.get("alg"), "ES256")
        self.assertEqual(header.get("kid"), KEY_ID)
        self.assertEqual(header.get("typ"), "JWT")
        self.assertEqual(claims.get("iss"), ISSUER)
        self.assertEqual(claims.get("aud"), "appstoreconnect-v1")
        now = time.time()
        self.assertGreater(claims["exp"], now, "token already expired")
        self.assertLessEqual(claims["exp"] - now, 20 * 60 + 5, "exp more than 20 minutes away: Apple refuses it")
        if "iat" in claims:
            self.assertLessEqual(claims["iat"], now + 5)
        self.assertEqual(len(sig), 64, "ES256 signature must be raw r||s (64 bytes), not DER")
        sigf = os.path.join(self.tmp, "sig.der")
        with open(sigf, "wb") as f:
            f.write(raw_to_der(sig))
        v = subprocess.run(["openssl", "dgst", "-sha256", "-verify", self.pub, "-signature", sigf],
                           input=("%s.%s" % (h, c)).encode(), capture_output=True)
        self.assertEqual(v.returncode, 0, "JWT signature does not verify with the key's public half: %s" % v.stdout)

    # ---- token ------------------------------------------------------------------
    def test_jwt_on_every_request(self):
        p = self.tool("create", self.csr, "com.esd.sis", "sis ci 1-1", tempfile.mkdtemp())
        self.assertEqual(p.returncode, 0, p.stderr)
        self.assertTrue(self.reqs())
        for r in self.reqs():
            auth = r["headers"].get("authorization", "")
            self.assertTrue(auth.startswith("Bearer "), "%s %s without a bearer token" % (r["method"], r["path"]))
            self.verify_jwt(auth[7:])

    def test_many_tokens_verify(self):
        # Many signatures: r and s with the high bit set (DER adds a 0x00) and,
        # now and then, a short r or s (DER drops leading zeros) both occur.
        p = self.tool(code="[print(a.token()) for _ in range(60)]")
        self.assertEqual(p.returncode, 0, p.stderr)
        toks = p.stdout.split()
        self.assertEqual(len(toks), 60)
        for t in toks:
            self.verify_jwt(t)

    def test_der_to_raw(self):
        r_short = bytes(range(1, 32))                 # 31 bytes: must be left-padded
        s_high = b"\x80" + bytes(range(2, 33))        # 32 bytes, high bit: DER carries 0x00 in front
        der = raw_to_der(b"\0" + r_short + s_high)
        self.assertEqual(der[3], 31)
        self.assertEqual(der[3 + 31 + 1 + 1], 33)
        p = self.tool(der.hex(), code="sys.stdout.write(a.der_to_raw(bytes.fromhex(sys.argv[2])).hex())")
        self.assertEqual(p.returncode, 0, p.stderr)
        self.assertEqual(p.stdout, (b"\0" + r_short + s_high).hex())

    # ---- create -----------------------------------------------------------------
    def test_create(self):
        out = tempfile.mkdtemp()
        p = self.tool("create", self.csr, "com.esd.sis", "sis ci 77-2", out)
        self.assertEqual(p.returncode, 0, p.stderr)
        lines = p.stdout.splitlines()
        self.assertEqual(sorted(lines), ["SIGNING_CERTIFICATE_ID=CERT-1", "SIGNING_PROFILE_ID=PROF-1"],
                         "stdout is appended to GITHUB_ENV: only KEY=VALUE lines")
        with open(os.path.join(out, "cert.cer"), "rb") as f:
            self.assertEqual(f.read(), self.cert_der, "cert.cer is not the DER certificate")
        with open(os.path.join(out, "profile.mobileprovision"), "rb") as f:
            self.assertEqual(f.read(), PROFILE_BYTES)

        gets = [r for r in self.reqs("GET") if r["path"] == "/v1/bundleIds"]
        self.assertTrue(gets, "no bundle id lookup")
        self.assertIn("com.esd.sis", gets[0]["query"].get("filter[identifier]", []))

        certs = [r for r in self.reqs("POST") if r["path"] == "/v1/certificates"]
        self.assertEqual(len(certs), 1, "want exactly one certificate created")
        d = certs[0]["body"]["data"]
        self.assertEqual(d["type"], "certificates")
        self.assertEqual(d["attributes"]["certificateType"], "DISTRIBUTION")
        csr = "".join(l for l in d["attributes"]["csrContent"].splitlines() if "-----" not in l)
        self.assertEqual(base64.b64decode(csr), self.csr_der, "csrContent is not the CSR")
        self.assertIn("application/json", certs[0]["headers"].get("content-type", ""))

        profs = [r for r in self.reqs("POST") if r["path"] == "/v1/profiles"]
        self.assertEqual(len(profs), 1, "want exactly one profile created")
        d = profs[0]["body"]["data"]
        self.assertEqual(d["type"], "profiles")
        self.assertEqual(d["attributes"]["name"], "sis ci 77-2")
        self.assertEqual(d["attributes"]["profileType"], "IOS_APP_STORE")
        self.assertEqual(d["relationships"]["bundleId"]["data"], {"type": "bundleIds", "id": "BID-APP"},
                         "the profile must name the exact bundle id, not a partial filter match")
        self.assertEqual(d["relationships"]["certificates"]["data"], [{"type": "certificates", "id": "CERT-1"}])
        self.assertIn("application/json", profs[0]["headers"].get("content-type", ""))
        self.assertFalse(self.reqs("DELETE"))

    def test_create_unknown_bundle_fails(self):
        p = self.tool("create", self.csr, "com.esd.nothere", "n", tempfile.mkdtemp())
        self.assertNotEqual(p.returncode, 0)
        self.assertFalse([r for r in self.reqs("POST") if r["path"] == "/v1/profiles"])
        self.assert_cert_reported(p)

    def test_certificate_refused(self):
        # 409: the team already has the maximum of distribution certificates.
        self.srv.state["fail"][("POST", "/v1/certificates")] = 409
        out = tempfile.mkdtemp()
        p = self.tool("create", self.csr, "com.esd.sis", "n", out)
        self.assertNotEqual(p.returncode, 0)
        self.assertFalse([r for r in self.reqs("POST") if r["path"] == "/v1/profiles"])
        self.assertNotIn("SIGNING_PROFILE_ID", p.stdout)

    def test_profile_refused_still_reports_certificate(self):
        self.srv.state["fail"][("POST", "/v1/profiles")] = 500
        p = self.tool("create", self.csr, "com.esd.sis", "n", tempfile.mkdtemp())
        self.assertNotEqual(p.returncode, 0)
        self.assertIn("SIGNING_CERTIFICATE_ID=CERT-1", p.stdout.splitlines(),
                      "a created certificate must be reported, or the revoke step leaks it")
        self.assertNotIn("SIGNING_PROFILE_ID", p.stdout)

    def assert_cert_reported(self, p):
        made = [r for r in self.reqs("POST") if r["path"] == "/v1/certificates"]
        if made:
            self.assertIn("SIGNING_CERTIFICATE_ID=CERT-1", p.stdout.splitlines(), "a created certificate was not reported")

    def test_bad_usage(self):
        for args in ([], ["create", self.csr, "com.esd.sis", "n"], ["delete", "C"], ["revoke", "C", "P"],
                     ["release", "com.esd.sis", "412", "C", "P"], ["release", "com.esd.sis", "412", "C"],
                     ["distribute", "com.esd.sis", "412", "crew"],
                     ["distribute", "com.esd.sis", "412", "crew", "note", "extra"]):
            self.setUp()
            p = self.tool(*args)
            self.assertNotEqual(p.returncode, 0, "usage %s accepted" % args)
            self.assertFalse(self.reqs(), "usage %s made a request" % args)

    # ---- delete -----------------------------------------------------------------
    def deleted(self):
        """Every resource a DELETE was sent for (a repeat of one counts once)."""
        return sorted({r["path"] for r in self.reqs("DELETE")})

    def test_delete_both(self):
        p = self.tool("delete", "CERT-9", "PROF-9")
        self.assertEqual(p.returncode, 0, p.stderr)
        self.assertEqual(self.deleted(), ["/v1/certificates/CERT-9", "/v1/profiles/PROF-9"])
        for r in self.reqs("DELETE"):
            self.verify_jwt(r["headers"]["authorization"][7:])
        self.assertEqual([r for r in self.reqs() if r["method"] != "DELETE"], [])

    def test_delete_dash_skips(self):
        for args, want in ((("-", "PROF-9"), ["/v1/profiles/PROF-9"]),
                           (("CERT-9", "-"), ["/v1/certificates/CERT-9"]),
                           (("-", "-"), [])):
            self.setUp()
            p = self.tool("delete", *args)
            self.assertEqual(p.returncode, 0, "%s: %s" % (args, p.stderr))
            self.assertEqual(self.deleted(), want, args)

    def test_delete_404_tolerated(self):
        self.srv.state["fail"].update({("DELETE", "/v1/certificates"): 404, ("DELETE", "/v1/profiles"): 404})
        p = self.tool("delete", "CERT-9", "PROF-9")
        self.assertEqual(p.returncode, 0, p.stderr)
        self.assertEqual(self.deleted(), ["/v1/certificates/CERT-9", "/v1/profiles/PROF-9"])

    def test_delete_other_errors_fail(self):
        for path, status in (("/v1/certificates", 500), ("/v1/profiles", 500), ("/v1/certificates", 401),
                             ("/v1/profiles", 403), ("/v1/certificates", 409)):
            self.setUp()
            self.srv.state["fail"][("DELETE", path)] = status
            p = self.tool("delete", "CERT-9", "PROF-9")
            self.assertNotEqual(p.returncode, 0, "%d on %s was ignored" % (status, path))

    def test_delete_certificate_before_profile(self):
        p = self.tool("delete", "CERT-9", "PROF-9")
        self.assertEqual(p.returncode, 0, p.stderr)
        self.assertEqual([r["path"] for r in self.reqs("DELETE")], ["/v1/certificates/CERT-9", "/v1/profiles/PROF-9"],
                         "the certificate must be revoked before its profile is deleted")

    def test_delete_failed_certificate_keeps_profile(self):
        for fault in (500, 401, 409, "drop"):
            self.setUp()
            self.srv.state["fail"][("DELETE", "/v1/certificates/CERT-9")] = fault
            p = self.tool("delete", "CERT-9", "PROF-9")
            self.assertEqual(p.returncode, 1, "%s on the certificate: want exit 1, got %d" % (fault, p.returncode))
            self.assertEqual(self.deleted(), ["/v1/certificates/CERT-9"],
                             "%s on the certificate: the profile was deleted anyway" % fault)

    def test_delete_failed_profile_fails(self):
        for fault in (500, 403, "drop"):
            self.setUp()
            self.srv.state["fail"][("DELETE", "/v1/profiles/PROF-9")] = fault
            p = self.tool("delete", "CERT-9", "PROF-9")
            self.assertEqual(p.returncode, 1, "%s on the profile: want exit 1, got %d" % (fault, p.returncode))
            self.assertEqual(self.deleted(), ["/v1/certificates/CERT-9", "/v1/profiles/PROF-9"])

    # ---- create: the ids reach GITHUB_ENV whatever fails after ----------------------
    def test_create_reports_ids_before_writing(self):
        for blocked, want in (("cert.cer", ["SIGNING_CERTIFICATE_ID=CERT-1"]),
                              ("profile.mobileprovision", ["SIGNING_CERTIFICATE_ID=CERT-1", "SIGNING_PROFILE_ID=PROF-1"])):
            self.setUp()
            out = tempfile.mkdtemp()
            os.mkdir(os.path.join(out, blocked))  # the file cannot be written
            p = self.tool("create", self.csr, "com.esd.sis", "n", out)
            self.assertNotEqual(p.returncode, 0, "writing %s over a directory succeeded" % blocked)
            for line in want:
                self.assertIn(line, p.stdout.splitlines(), "%s not reported when %s could not be written" % (line, blocked))

    def test_create_reports_ids_on_broken_content(self):
        for field, want in (("cert_b64", ["SIGNING_CERTIFICATE_ID=CERT-1"]),
                            ("prof_b64", ["SIGNING_CERTIFICATE_ID=CERT-1", "SIGNING_PROFILE_ID=PROF-1"])):
            self.setUp()
            self.srv.state[field] = "abcde"  # not base64 (bad padding)
            p = self.tool("create", self.csr, "com.esd.sis", "n", tempfile.mkdtemp())
            self.assertNotEqual(p.returncode, 0, "broken %s accepted" % field)
            for line in want:
                self.assertIn(line, p.stdout.splitlines(), "%s not reported on broken %s" % (line, field))

    def test_create_flushes_certificate_id(self):
        # The id must be on stdout while the run is still going: a runner that
        # cancels the job kills the process, and unflushed output is lost.
        self.srv.state["fail"][("POST", "/v1/profiles")] = "hang"
        out = tempfile.mkdtemp()
        p = subprocess.Popen([sys.executable, "-c", self.prog("a.main(['asc_signing.py'] + sys.argv[2:])"), self.api,
                              "create", self.csr, "com.esd.sis", "n", out],
                             env=self.env(), stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
        try:
            ready, _, _ = select.select([p.stdout], [], [], 6)
            line = p.stdout.readline().decode() if ready else ""
        finally:
            p.kill()
            p.wait()
            p.stdout.close()
        self.assertEqual(line.strip(), "SIGNING_CERTIFICATE_ID=CERT-1",
                         "the certificate id was not flushed before the profile request")

    # ---- call(): a network failure -------------------------------------------------
    def test_connection_refused_is_reported_briefly(self):
        s = socket.socket()
        s.bind(("127.0.0.1", 0))
        port = s.getsockname()[1]
        s.close()
        p = self.tool("distribute", "com.esd.sis", "412", "crew", "n", api="http://127.0.0.1:%d/v1" % port)
        self.assertNotEqual(p.returncode, 0)
        self.assertIn("GET", p.stderr)
        self.assertIn("/apps", p.stderr)
        self.assertIn("URLError", p.stderr)
        self.assertNotIn("Traceback", p.stderr)

    def test_dropped_connection_is_reported_without_body(self):
        self.srv.state["fail"][("PATCH", "/v1/betaBuildLocalizations/L-EN")] = "drop"
        p = self.tool("distribute", "com.esd.sis", "412", "crew", "SECRET-NOTE-BODY", ASC_POLL_SECONDS="0")
        self.assertNotEqual(p.returncode, 0)
        self.assertIn("PATCH", p.stderr)
        self.assertIn("/betaBuildLocalizations/L-EN", p.stderr)
        self.assertNotIn("SECRET-NOTE-BODY", p.stderr + p.stdout, "the request body was printed")
        self.assertNotIn("Traceback", p.stderr)

    # ---- distribute ------------------------------------------------------------------
    def dist(self, groups="crew", note="Note", **extra):
        extra.setdefault("ASC_POLL_SECONDS", "0")
        extra.setdefault("ASC_POLL_LIMIT_SECONDS", "30")
        return self.tool("distribute", "com.esd.sis", "412", groups, note, **extra)

    def find(self, method, path):
        return [r for r in self.reqs(method) if r["path"] == path]

    def group_adds(self):
        return sorted(r["path"].split("/")[3] for r in self.reqs("POST") if r["path"].endswith("/relationships/builds"))

    def review_reqs(self):
        return [r for r in self.reqs() if "betaAppReviewSubmission" in r["path"]]

    def group_lines(self, p, name):
        """The output lines naming this group as a whole word."""
        rx = re.compile(r"(?<![\w-])%s(?![\w-])" % re.escape(name))
        return [l for l in (p.stdout + p.stderr).splitlines() if rx.search(l)]

    GROUP_LINE = re.compile(r"^group #\d+: (internal|external), added=(\S+) testers=(\S+)$")

    def group_line_matches(self, p):
        return [m for m in map(self.GROUP_LINE.match, (p.stdout + p.stderr).splitlines()) if m]

    def assert_group_line(self, p, name, internal, testers):
        """Contract: one line per group with internal/external, the added state and a tester count.
        Group names are private: the name itself is never printed."""
        self.assertEqual(self.group_lines(p, name), [], "the group name %r was printed" % name)
        kind = "internal" if internal else "external"
        lines = [m for m in self.group_line_matches(p) if m.group(1) == kind and m.group(3) == str(testers)]
        self.assertGreaterEqual(len(lines), 1, "want a %s line with testers=%d, got %r" % (kind, testers, p.stdout + p.stderr))
        for m in lines:
            if internal:
                self.assertEqual(m.group(2), "auto", "an internal group must be logged as added automatically")
            else:
                self.assertIn(m.group(2), ("yes", "already"), "no added state on the external line")

    def whats_new(self):
        writes = [r for r in self.reqs() if r["path"].startswith("/v1/betaBuildLocalizations") and r["method"] in ("PATCH", "POST")]
        self.assertEqual(len(writes), 1, "want one localization write, got %s" % [(r["method"], r["path"]) for r in writes])
        return writes[0]["body"]["data"]["attributes"]["whatsNew"]

    def test_distribute_full_sequence(self):
        self.srv.state["builds"] = [None, "PROCESSING", "VALID"]
        p = self.dist(note='  Line one\nLine "two" şğ  \n')
        self.assertEqual(p.returncode, 0, p.stderr)
        rs = self.reqs()
        self.assertEqual((rs[0]["method"], rs[0]["path"]), ("GET", "/v1/apps"))
        self.assertEqual(rs[0]["query"].get("filter[bundleId]"), ["com.esd.sis"])
        builds = self.find("GET", "/v1/builds")
        self.assertEqual(len(builds), 3, "an empty list or PROCESSING must keep polling until VALID")
        for b in builds:
            self.assertEqual(b["query"].get("filter[app]"), ["APP-1"], "the build was looked up under a partial bundle match")
            self.assertEqual(b["query"].get("filter[version]"), ["412"])
            self.assertEqual(b["query"].get("limit"), ["1"])
        self.assertTrue(self.find("GET", "/v1/builds/BUILD-1/betaBuildLocalizations"))
        patch = self.find("PATCH", "/v1/betaBuildLocalizations/L-EN")
        self.assertEqual(len(patch), 1, "the en-US localization was not updated")
        self.assertEqual(patch[0]["body"]["data"]["type"], "betaBuildLocalizations")
        self.assertEqual(patch[0]["body"]["data"]["id"], "L-EN")
        self.assertEqual(self.whats_new(), 'Line one\nLine "two" şğ')
        self.assertIn("application/json", patch[0]["headers"].get("content-type", ""))
        lg = self.find("GET", "/v1/apps/APP-1/betaGroups")
        self.assertEqual(len(lg), 1)
        self.assertEqual(lg[0]["query"].get("limit"), ["200"])
        self.assertEqual(self.group_adds(), ["G-EXT"], "only the external crew group, nothing else")
        self.assert_group_line(p, "crew", True, 0)
        self.assert_group_line(p, "crew", False, 0)
        for r in self.reqs("POST"):
            if r["path"].endswith("/relationships/builds"):
                self.assertEqual(r["body"], {"data": [{"type": "builds", "id": "BUILD-1"}]})
        self.assertEqual(len(self.find("GET", "/v1/builds/BUILD-1/betaAppReviewSubmission")), 1)
        sub = self.find("POST", "/v1/betaAppReviewSubmissions")
        self.assertEqual(len(sub), 1, "an external group needs a beta review submission")
        self.assertEqual(sub[0]["body"]["data"]["type"], "betaAppReviewSubmissions")
        self.assertEqual(sub[0]["body"]["data"]["relationships"]["build"]["data"], {"type": "builds", "id": "BUILD-1"})
        order = [next(i for i, r in enumerate(rs) if pred(r)) for pred in (
            lambda r: r["path"] == "/v1/builds",
            lambda r: r["method"] == "PATCH",
            lambda r: r["path"].endswith("/betaGroups"),
            lambda r: r["path"].endswith("/relationships/builds"),
            lambda r: "betaAppReviewSubmission" in r["path"])]
        self.assertEqual(order, sorted(order), "requests out of the contract order")
        self.assertEqual([r for r in rs if r["method"] == "DELETE"], [])

    def test_distribute_posts_en_us_when_missing(self):
        self.srv.state["locs"] = [("L-DE", "de-DE")]
        p = self.dist(note="Hello")
        self.assertEqual(p.returncode, 0, p.stderr)
        self.assertFalse(self.reqs("PATCH"), "another locale was overwritten")
        post = self.find("POST", "/v1/betaBuildLocalizations")
        self.assertEqual(len(post), 1)
        d = post[0]["body"]["data"]
        self.assertEqual(d["type"], "betaBuildLocalizations")
        self.assertEqual(d["attributes"]["locale"], "en-US")
        self.assertEqual(d["attributes"]["whatsNew"], "Hello")
        self.assertEqual(d["relationships"]["build"]["data"], {"type": "builds", "id": "BUILD-1"})

    def test_distribute_note_default_and_limit(self):
        for note, want in (("", "Bug fixes and improvements."), ("  \n\t ", "Bug fixes and improvements."),
                           (" " + "ş" * 4100 + "\n", "ş" * 4000), ("x" * 4000, "x" * 4000)):
            self.setUp()
            p = self.dist(note=note)
            self.assertEqual(p.returncode, 0, p.stderr)
            self.assertEqual(self.whats_new(), want, "note %r" % note[:20])

    def test_distribute_internal_only_skips_review(self):
        p = self.dist(groups="other")
        self.assertEqual(p.returncode, 0, p.stderr)
        self.assertEqual(self.group_adds(), [], "an internal group was POSTed to")
        self.assert_group_line(p, "other", True, 0)
        self.assertEqual(self.review_reqs(), [], "an internal-only distribution touched beta review")

    def test_distribute_groups_are_stripped(self):
        p = self.dist(groups=" other , Friends ")
        self.assertEqual(p.returncode, 0, p.stderr)
        self.assertEqual(self.group_adds(), ["G-FR"])
        self.assertEqual(len(self.find("POST", "/v1/betaAppReviewSubmissions")), 1)

    def test_distribute_no_matching_group(self):
        p = self.dist(groups="nobody,ghost")
        self.assertNotEqual(p.returncode, 0)
        self.assertIn("no TestFlight group matched the configured names (2 configured, the app has 5 groups)", p.stderr)
        for name in ("nobody", "ghost", "crew", "other", "Friends"):
            self.assertEqual(self.group_lines(p, name), [], "the error must give counts, never a group name: %r" % name)
        self.assertEqual(self.group_adds(), [])
        self.assertEqual(self.review_reqs(), [])

    def test_distribute_is_idempotent(self):
        self.srv.state["review"] = True
        self.srv.state["fail"][("POST", "/v1/betaGroups/G-EXT/relationships/builds")] = 409
        p = self.dist()
        self.assertEqual(p.returncode, 0, p.stderr)
        self.assertEqual(self.group_adds(), ["G-EXT"])
        self.assertIn("already", (p.stdout + p.stderr).lower(), "a re-run does not report the existing submission")
        self.assertEqual(len(self.find("GET", "/v1/builds/BUILD-1/betaAppReviewSubmission")), 1)
        self.assertEqual(self.find("POST", "/v1/betaAppReviewSubmissions"), [], "a second submission was posted")

    def test_distribute_group_names_ignore_case(self):
        for groups in ("crew", " CrEw "):
            self.setUp()
            self.srv.state["groups"] = [("G-INT", "CREW", True), ("G-EXT", "Crew", False), ("G-FR", "Friends", False)]
            p = self.dist(groups=groups)
            self.assertEqual(p.returncode, 0, "%r: %s" % (groups, p.stderr))
            self.assertEqual(self.group_adds(), ["G-EXT"], groups)
            self.assert_group_line(p, "CREW", True, 0)
            self.assertEqual(len(self.find("POST", "/v1/betaAppReviewSubmissions")), 1, groups)

    def test_fake_refuses_internal_group_like_apple(self):
        """Guards the fake: if it stopped refusing, the internal-group tests would prove nothing."""
        import urllib.request, urllib.error
        req = urllib.request.Request(self.api + "/betaGroups/G-INT/relationships/builds", method="POST",
                                     data=b'{"data":[{"type":"builds","id":"BUILD-1"}]}',
                                     headers={"Content-Type": "application/json"})
        with self.assertRaises(urllib.error.HTTPError) as e:
            urllib.request.urlopen(req)
        self.assertEqual(e.exception.code, 422)
        self.assertIn("cannot be assigned to this internal group", e.exception.read().decode())

    def test_distribute_group_add_errors(self):
        for status in (401, 403, 404, 500):
            self.setUp()
            self.srv.state["fail"][("POST", "/v1/betaGroups/G-EXT/relationships/builds")] = status
            p = self.dist()
            self.assertNotEqual(p.returncode, 0, "%d on group add was ignored" % status)

    def test_distribute_review_post_4xx_warns_and_succeeds(self):
        for status in (400, 403, 409, 422):
            self.setUp()
            self.srv.state["fail"][("POST", "/v1/betaAppReviewSubmissions")] = status
            p = self.dist()
            self.assertEqual(p.returncode, 0, "%d on the review POST failed the run: %s" % (status, p.stderr))
            self.assertEqual(len(self.find("POST", "/v1/betaAppReviewSubmissions")), 1, status)
            warns = [l for l in (p.stdout + p.stderr).splitlines() if l.startswith("::warning::")]
            self.assertTrue(warns, "%d: no ::warning:: line in %r" % (status, p.stdout + p.stderr))
            self.assertTrue(any(re.search(r"(?<!\d)%d(?!\d)" % status, l) for l in warns),
                            "%d: the warning does not carry the status: %r" % (status, warns))

    def test_distribute_review_post_5xx_fails(self):
        for status in (500, 503):
            self.setUp()
            self.srv.state["fail"][("POST", "/v1/betaAppReviewSubmissions")] = status
            p = self.dist(ASC_POLL_LIMIT_SECONDS="3")
            self.assertNotEqual(p.returncode, 0, "%d on the review POST was ignored" % status)
            self.assertFalse(any(l.startswith("::warning::") and str(status) in l
                                 for l in (p.stdout + p.stderr).splitlines()), "%d was downgraded to a warning" % status)

    # GROUPS="*": every beta group of the app. Unique names so each group's line is unambiguous.
    STAR_GROUPS = [("G-A", "Alpha", True), ("G-B", "Beta Club", False), ("G-C", "Gamma", False), ("G-D", "Delta", True)]
    STAR_TESTERS = {"G-A": ["a@mail.test", "a2@mail.test"], "G-B": ["b1@mail.test", "b2@sis.test", "b3@mail.test"],
                    "G-C": [], "G-D": ["d@mail.test"]}

    def star(self, groups=None, testers=None, **extra):
        self.srv.state["groups"] = groups or self.STAR_GROUPS
        self.srv.state["testers"] = testers or self.STAR_TESTERS
        p = self.dist(groups="*", **extra)
        out = p.stdout + p.stderr
        for e in ("@mail.test", "@sis.test", "a@mail", "b2@"):
            self.assertNotIn(e, out, "a tester email reached the log")
        return p

    def test_distribute_star_reaches_every_group(self):
        p = self.star()
        self.assertEqual(p.returncode, 0, p.stderr)
        self.assertEqual(self.group_adds(), ["G-B", "G-C"], "every external group, no internal group")
        for gid, name, internal in self.STAR_GROUPS:
            self.assert_group_line(p, name, internal, len(self.STAR_TESTERS[gid]))
        self.assertEqual(len(self.find("GET", "/v1/builds/BUILD-1/betaAppReviewSubmission")), 1)
        sub = self.find("POST", "/v1/betaAppReviewSubmissions")
        self.assertEqual(len(sub), 1, "external groups got the build: beta review must be submitted")
        self.assertEqual(sub[0]["body"]["data"]["relationships"]["build"]["data"], {"type": "builds", "id": "BUILD-1"})

    def test_distribute_star_409_means_already_there(self):
        self.srv.state["fail"][("POST", "/v1/betaGroups/G-C/relationships/builds")] = 409
        p = self.star()
        self.assertEqual(p.returncode, 0, p.stderr)
        self.assertEqual(self.group_adds(), ["G-B", "G-C"])
        self.assert_group_line(p, "Gamma", False, 0)
        self.assertEqual(len(self.find("POST", "/v1/betaAppReviewSubmissions")), 1)

    def test_distribute_star_internal_only_skips_review(self):
        p = self.star(groups=[("G-A", "Alpha", True), ("G-D", "Delta", True)])
        self.assertEqual(p.returncode, 0, p.stderr)
        self.assertEqual(self.group_adds(), [], "an internal group was POSTed to")
        self.assert_group_line(p, "Alpha", True, 2)
        self.assert_group_line(p, "Delta", True, 1)
        self.assertEqual(self.find("POST", "/v1/betaAppReviewSubmissions"), [], "no external group, yet review submitted")

    def test_distribute_star_existing_review_is_logged_not_reposted(self):
        self.srv.state["review"] = "IN_REVIEW"
        p = self.star()
        self.assertEqual(p.returncode, 0, p.stderr)
        self.assertEqual(len(self.find("GET", "/v1/builds/BUILD-1/betaAppReviewSubmission")), 1)
        self.assertEqual(self.find("POST", "/v1/betaAppReviewSubmissions"), [], "a second submission was posted")
        self.assertIn("IN_REVIEW", p.stdout + p.stderr, "the existing submission's state is not logged")

    def test_distribute_named_groups_still_restrict(self):
        for groups in ("gamma", "Alpha, GAMMA"):
            self.setUp()
            self.srv.state["groups"] = self.STAR_GROUPS
            self.srv.state["testers"] = self.STAR_TESTERS
            p = self.dist(groups=groups)
            self.assertEqual(p.returncode, 0, p.stderr)
            self.assertEqual(self.group_adds(), ["G-C"], "%r reached other groups" % groups)
            self.assertEqual(self.group_lines(p, "Beta Club"), [], "%r: an unnamed group was handled" % groups)
            self.assertEqual(self.group_lines(p, "Delta"), [], "%r: an unnamed group was handled" % groups)

    def test_distribute_tester_count_failure_shows_unknown(self):
        for status in (403, 404, 500):
            self.setUp()
            self.srv.state["fail"][("GET", "/v1/betaGroups/G-B/betaTesters")] = status
            self.srv.state["fail"][("GET", "/v1/betaGroups/G-A/betaTesters")] = status
            p = self.star()
            self.assertEqual(p.returncode, 0, "%d on a tester count stopped the run: %s" % (status, p.stderr))
            for name in ("Beta Club", "Alpha"):
                self.assertEqual(self.group_lines(p, name), [], (status, name))
            unknown = [m for m in self.group_line_matches(p) if m.group(3) == "?"]
            self.assertEqual(len(unknown), 2, "%d: the two failed counts must show testers=?: %r" % (status, p.stdout))
            self.assertEqual(self.group_adds(), ["G-B", "G-C"], "%d: a group was skipped" % status)
            self.assert_group_line(p, "Gamma", False, 0)
            self.assert_group_line(p, "Delta", True, 1)
            self.assertEqual(len(self.find("POST", "/v1/betaAppReviewSubmissions")), 1, status)

    def test_distribute_tester_count_beyond_one_page(self):
        many = {"G-A": [], "G-B": ["t%d@mail.test" % i for i in range(250)], "G-C": [], "G-D": []}
        p = self.star(testers=many)
        self.assertEqual(p.returncode, 0, p.stderr)
        self.assert_group_line(p, "Beta Club", False, 250)

    def test_distribute_failed_build_stops_at_once(self):
        for state in ("FAILED", "INVALID"):
            self.setUp()
            self.srv.state["builds"] = ["PROCESSING", state]
            t0 = time.time()
            p = self.dist(ASC_POLL_SECONDS="0.3")
            self.assertNotEqual(p.returncode, 0, state)
            self.assertLess(time.time() - t0, 10)
            self.assertEqual(len(self.find("GET", "/v1/builds")), 2, "%s: polled on" % state)
            self.assertEqual(self.reqs()[-1]["path"], "/v1/builds", "%s: went on after the build failed" % state)

    def test_distribute_deadline(self):
        for states, name in ((["PROCESSING"], "PROCESSING"), ([None], None)):
            self.setUp()
            self.srv.state["builds"] = states
            t0 = time.time()
            p = self.dist(ASC_POLL_SECONDS="1", ASC_POLL_LIMIT_SECONDS="2.5")
            self.assertNotEqual(p.returncode, 0)
            builds = self.find("GET", "/v1/builds")
            self.assertGreaterEqual(len(builds), 2, "gave up before the deadline")
            self.assertLessEqual(self.reqs()[-1]["t"], t0 + 2.5 + 0.5, "a request after the deadline")
            self.assertEqual(self.reqs()[-1]["path"], "/v1/builds")
            if name:
                self.assertIn(name, p.stderr, "the timeout does not name the state")

    def test_distribute_exact_app_only(self):
        self.srv.state["apps"] = [("APP-W", "com.esd.sis.widget")]
        p = self.dist()
        self.assertNotEqual(p.returncode, 0)
        self.assertEqual(self.find("GET", "/v1/builds"), [], "a partial bundle id match was used")

    # ---- cleanup: leftovers of earlier runs ---------------------------------------
    @staticmethod
    def ago(hours, form="+0000"):
        """An App Store Connect createdDate `hours` ago, in UTC."""
        t = datetime.datetime.now(datetime.timezone.utc) - datetime.timedelta(hours=hours)
        return t.strftime("%Y-%m-%dT%H:%M:%S.000") + form

    def cleanup(self, *args):
        # A non-UTC zone: an age computed from a naive local time is off by 9 h.
        return self.tool("cleanup", *args, TZ="JST-9")

    def test_cleanup_deletes_only_old_sis_ci_profiles(self):
        self.srv.state["profiles"] = [
            ("P-OLD", "sis ci 5150-1", self.ago(7), ["C-OLD1", "C-OLD2"]),
            ("P-NEW", "sis ci 5151-1", self.ago(5), ["C-NEW"]),  # a run still in flight
            ("P-HAND", "App Store sis", self.ago(500), ["C-HAND"]),
            ("P-MY", "my sis ci 1", self.ago(500), ["C-MY"]),
            ("P-X", "sis cix 1", self.ago(500), ["C-X"]),
            ("P-CASE", "SIS CI 1-1", self.ago(500), ["C-CASE"]),
            # The long-lived identity: never touched, however old.
            ("P-DIST", "sis ci distribution", self.ago(9000), ["C-DIST"]),
            ("P-NODASH", "sis ci 5150", self.ago(500), ["C-ND"]),
            ("P-TAIL", "sis ci 5150-1 old", self.ago(500), ["C-TAIL"]),
            ("P-TRAIL", "sis ci 5150-1 ", self.ago(500), ["C-TRAIL"]),
            ("P-LEAD", " sis ci 5150-1", self.ago(500), ["C-LEAD"]),
            ("P-ALPHA", "sis ci 5150-a", self.ago(500), ["C-ALPHA"]),
            ("P-NL", "sis ci 5150-1\n", self.ago(500), ["C-NL"]),
        ]
        p = self.cleanup()
        self.assertEqual(p.returncode, 0, p.stderr)
        self.assertEqual(self.deleted(), ["/v1/certificates/C-OLD1", "/v1/certificates/C-OLD2", "/v1/profiles/P-OLD"],
                         "cleanup must delete exactly the sis ci profile older than 6 h and its certificates")
        lists = self.find("GET", "/v1/profiles")
        self.assertTrue(lists, "the profiles were not listed")
        self.assertEqual(lists[0]["query"].get("limit"), ["200"])
        listed = sorted(r["path"] for r in self.reqs("GET") if r["path"].endswith("/certificates"))
        self.assertNotIn("/v1/profiles/P-HAND/certificates", listed)
        for r in self.reqs("DELETE"):
            self.verify_jwt(r["headers"]["authorization"][7:])

    def test_cleanup_age_argument(self):
        for args, created, deleted in ((("0",), self.ago(1 / 60), True), (("24",), self.ago(7), False),
                                       ((), self.ago(6 + 1 / 60), True), ((), self.ago(6 - 1 / 60), False)):
            self.setUp()
            self.srv.state["profiles"] = [("P-1", "sis ci 1-1", created, ["C-1"])]
            p = self.cleanup(*args)
            self.assertEqual(p.returncode, 0, p.stderr)
            want = ["/v1/certificates/C-1", "/v1/profiles/P-1"] if deleted else []
            self.assertEqual(self.deleted(), want, "cleanup %s on a profile created %s" % (args, created))

    def test_cleanup_profile_without_certificate(self):
        self.srv.state["profiles"] = [("P-1", "sis ci 1-1", self.ago(7), [])]
        p = self.cleanup()
        self.assertEqual(p.returncode, 0, p.stderr)
        self.assertEqual(self.deleted(), ["/v1/profiles/P-1"])

    def test_cleanup_date_forms(self):
        for form in ("Z", "+0000", "+00:00"):
            self.setUp()
            self.srv.state["profiles"] = [("P-1", "sis ci 1-1", self.ago(7, form), ["C-1"]),
                                          ("P-2", "sis ci 2-1", self.ago(5, form), ["C-2"])]
            p = self.cleanup()
            self.assertEqual(p.returncode, 0, "%s: %s" % (form, p.stderr))
            self.assertEqual(self.deleted(), ["/v1/certificates/C-1", "/v1/profiles/P-1"], form)

    def test_cleanup_unparseable_date_fails(self):
        self.srv.state["profiles"] = [("P-1", "sis ci 1-1", "yesterday", ["C-1"])]
        p = self.cleanup()
        self.assertNotEqual(p.returncode, 0, "an unparseable createdDate was accepted")
        self.assertEqual(self.deleted(), [], "a profile of unknown age was deleted")

    def test_cleanup_404_is_fine(self):
        self.srv.state["profiles"] = [("P-1", "sis ci 1-1", self.ago(7), ["C-1"])]
        self.srv.state["fail"].update({("DELETE", "/v1/certificates"): 404, ("DELETE", "/v1/profiles"): 404})
        p = self.cleanup()
        self.assertEqual(p.returncode, 0, p.stderr)
        self.assertEqual(self.deleted(), ["/v1/certificates/C-1", "/v1/profiles/P-1"])

    def test_cleanup_failed_delete_tries_the_rest(self):
        # A profile is deleted only once all its certificates went; every
        # other delete is still tried; the run then exits 1.
        for path, fault, kept in (("/v1/certificates/C-1", 500, "/v1/profiles/P-1"),
                                  ("/v1/certificates/C-2", "drop", "/v1/profiles/P-1"),
                                  ("/v1/certificates/C-3", "drop", "/v1/profiles/P-2"),
                                  ("/v1/profiles/P-1", 500, None)):
            self.setUp()
            self.srv.state["profiles"] = [("P-1", "sis ci 1-1", self.ago(9), ["C-1", "C-2"]),
                                          ("P-2", "sis ci 2-1", self.ago(8), ["C-3"])]
            self.srv.state["fail"][("DELETE", path)] = fault
            p = self.cleanup()
            self.assertEqual(p.returncode, 1, "%s on %s: want exit 1, got %d" % (fault, path, p.returncode))
            want = [d for d in ["/v1/certificates/C-1", "/v1/certificates/C-2", "/v1/certificates/C-3",
                                "/v1/profiles/P-1", "/v1/profiles/P-2"] if d != kept]
            self.assertEqual(self.deleted(), want, "%s on %s: wrong deletes" % (fault, path))

    def test_cleanup_certificates_before_their_profile(self):
        self.srv.state["profiles"] = [("P-1", "sis ci 1-1", self.ago(9), ["C-1", "C-2"]),
                                      ("P-2", "sis ci 2-1", self.ago(8), ["C-3"])]
        p = self.cleanup()
        self.assertEqual(p.returncode, 0, p.stderr)
        order = [r["path"] for r in self.reqs("DELETE")]
        for prof, certs in (("/v1/profiles/P-1", ["C-1", "C-2"]), ("/v1/profiles/P-2", ["C-3"])):
            for c in certs:
                self.assertLess(order.index("/v1/certificates/" + c), order.index(prof),
                                "%s deleted before its certificate %s: %s" % (prof, c, order))

    def test_cleanup_prints_ids_not_names_or_content(self):
        self.srv.state["profiles"] = [("P-OLD", "sis ci 90817263-4", self.ago(7), ["C-OLD"]),
                                      ("P-NEW", "sis ci 51846029-7", self.ago(1), ["C-NEW"]),
                                      ("P-HAND", "HANDMADE-PROFILE", self.ago(99), ["C-HAND"]),
                                      ("P-DIST", "sis ci distribution", self.ago(99), ["C-DIST"])]
        p = self.cleanup()
        self.assertEqual(p.returncode, 0, p.stderr)
        out = p.stdout + p.stderr
        self.assertIn("P-OLD", out, "the deleted profile's id is not reported")
        self.assertEqual(self.deleted(), ["/v1/certificates/C-OLD", "/v1/profiles/P-OLD"])
        for leak in ("90817263", "51846029", "HANDMADE-PROFILE", "distribution", "Şirket", CONTENT_MARK, CONTENT_MARK[:24]):
            self.assertNotIn(leak, out, "cleanup printed %r" % leak)

    def test_cleanup_bad_usage(self):
        for args in (["abc"], ["1", "2"]):
            self.setUp()
            p = self.tool("cleanup", *args)
            self.assertNotEqual(p.returncode, 0, "cleanup %s accepted" % args)
            self.assertFalse(self.reqs(), "cleanup %s made a request" % args)
            self.assertIn("cleanup", p.stdout + p.stderr, "cleanup %s does not show the usage" % args)

    # ---- fetch: the long-lived identity every run signs with ----------------------
    WARN = re.compile(r"^::warning::The iOS signing (certificate|profile) expires in (\d+) days; "
                      r"rotate it \(docs/DELIVERY\.md\)$")

    @staticmethod
    def until(days, form="+0000"):
        """An App Store Connect expirationDate `days` from now, in UTC."""
        t = datetime.datetime.now(datetime.timezone.utc) + datetime.timedelta(days=days)
        return t.strftime("%Y-%m-%dT%H:%M:%S.000") + form

    def identity(self, profiles, certs=None):
        """profiles: (id, name, created, state, [cert ids], expirationDate or None);
        certs: {id: attribute overrides}. Each profile and certificate has its own content."""
        st = self.srv.state
        st["profiles"] = [(i, n, c, cs) for i, n, c, _, cs, _ in profiles]
        for i, _, _, state, _, exp in profiles:
            st["pattrs"][i] = {"profileState": state, "expirationDate": exp,
                               "profileContent": base64.b64encode(PROFILE_BYTES + i.encode()).decode()}
        for _, _, _, _, cs, _ in profiles:
            for c in cs:
                st["cattrs"][c] = dict({"expirationDate": self.until(300),
                                        "certificateContent": base64.b64encode(self.cert_der + c.encode()).decode()},
                                       **(certs or {}).get(c, {}))

    def healthy(self, cert_exp=300, prof_exp=300):
        self.identity([("P-D", "sis ci distribution", self.ago(240), "ACTIVE", ["C-D"],
                        None if prof_exp is None else self.until(prof_exp))],
                      {"C-D": {"expirationDate": None if cert_exp is None else self.until(cert_exp)}})

    def fetch(self, name="sis ci distribution"):
        out = tempfile.mkdtemp()
        # A non-UTC zone: days left computed from a naive local time are off by 9 h.
        p = self.tool("fetch", name, out, TZ="JST-9")
        self.assertEqual({r["method"] for r in self.reqs()} - {"GET"}, set(), "fetch must only read")
        return p, out

    def ids(self, p):
        return sorted(l for l in p.stdout.splitlines() if not l.startswith("::warning::"))

    def warnings(self, p):
        return [self.WARN.match(l).groups() for l in (p.stdout + p.stderr).splitlines() if self.WARN.match(l)]

    def written(self, out):
        with open(os.path.join(out, "cert.cer"), "rb") as f, open(os.path.join(out, "profile.mobileprovision"), "rb") as g:
            return f.read(), g.read()

    def test_fetch_writes_identity_prints_ids(self):
        self.healthy()
        p, out = self.fetch()
        self.assertEqual(p.returncode, 0, p.stderr)
        self.assertEqual(self.ids(p), ["SIGNING_CERTIFICATE_ID=C-D", "SIGNING_PROFILE_ID=P-D"],
                         "stdout must be exactly the two id lines")
        self.assertEqual(self.warnings(p), [])
        self.assertEqual(self.written(out), (self.cert_der + b"C-D", PROFILE_BYTES + b"P-D"))
        lists = self.find("GET", "/v1/profiles")
        self.assertEqual(len(lists), 1)
        self.assertEqual(lists[0]["query"].get("filter[name]"), ["sis ci distribution"])
        self.assertEqual(lists[0]["query"].get("limit"), ["200"])
        self.assertEqual(len(self.find("GET", "/v1/profiles/P-D/certificates")), 1)
        for r in self.reqs():
            self.verify_jwt(r["headers"]["authorization"][7:])
        out_text = p.stdout + p.stderr
        for leak in ("sis ci distribution", "Şirket", "Apple Distribution",
                     base64.b64encode(self.cert_der + b"C-D").decode()[:40],
                     base64.b64encode(PROFILE_BYTES + b"P-D").decode()[:40], "UUID-P-D"):
            self.assertNotIn(leak, out_text, "fetch printed %r" % leak)

    def test_fetch_picks_exact_active_newest(self):
        # The list is in no date order: neither the first nor the last is the newest.
        self.identity([
            ("P-MID", "sis ci distribution", self.ago(24 * 30), "ACTIVE", ["C-MID"], self.until(300)),
            ("P-NEW", "sis ci distribution", self.ago(24 * 2), "ACTIVE", ["C-NEW"], self.until(300)),
            ("P-OLD", "sis ci distribution", self.ago(24 * 400), "ACTIVE", ["C-OLD"], self.until(300)),
            ("P-INV", "sis ci distribution", self.ago(1), "INVALID", ["C-INV"], self.until(300)),
            ("P-LONG", "sis ci distribution 2", self.ago(1), "ACTIVE", ["C-LONG"], self.until(300)),
            ("P-PRE", "old sis ci distribution", self.ago(1), "ACTIVE", ["C-PRE"], self.until(300)),
            ("P-CASE", "SIS CI DISTRIBUTION", self.ago(1), "ACTIVE", ["C-CASE"], self.until(300)),
            ("P-SP", "sis ci distribution ", self.ago(1), "ACTIVE", ["C-SP"], self.until(300)),
        ])
        p, out = self.fetch()
        self.assertEqual(p.returncode, 0, p.stderr)
        self.assertEqual(self.ids(p), ["SIGNING_CERTIFICATE_ID=C-NEW", "SIGNING_PROFILE_ID=P-NEW"])
        self.assertEqual(self.written(out), (self.cert_der + b"C-NEW", PROFILE_BYTES + b"P-NEW"))

    def test_fetch_certificate_choice(self):
        for certs, types, want in ((["C-DEV", "C-NOTYPE", "C-DIST"], {"C-DEV": "DEVELOPMENT", "C-NOTYPE": None}, "C-NOTYPE"),
                                   (["C-DEV", "C-DIST", "C-DIST2"], {"C-DEV": "IOS_DEVELOPMENT"}, "C-DIST")):
            self.setUp()
            self.identity([("P-D", "sis ci distribution", self.ago(240), "ACTIVE", certs, self.until(300))],
                          {c: {"certificateType": t} for c, t in types.items()})
            p, out = self.fetch()
            self.assertEqual(p.returncode, 0, "%s: %s" % (certs, p.stderr))
            self.assertEqual(self.ids(p), ["SIGNING_CERTIFICATE_ID=" + want, "SIGNING_PROFILE_ID=P-D"], certs)
            self.assertEqual(self.written(out)[0], self.cert_der + want.encode(), certs)

    def test_fetch_no_active_profile(self):
        for profiles in ([],
                         [("P-INV", "sis ci distribution", self.ago(1), "INVALID", ["C-1"], self.until(300))],
                         [("P-LONG", "sis ci distribution 2", self.ago(1), "ACTIVE", ["C-1"], self.until(300)),
                          ("P-CASE", "SIS CI DISTRIBUTION", self.ago(1), "ACTIVE", ["C-2"], self.until(300))]):
            self.setUp()
            self.identity(profiles)
            p, out = self.fetch()
            self.assertNotEqual(p.returncode, 0, "%s accepted" % [x[:2] for x in profiles])
            self.assertIn("no active profile named", p.stdout + p.stderr)
            self.assertIn("run the iOS signing bootstrap workflow", p.stdout + p.stderr)
            self.assertNotIn("SIGNING_", p.stdout)

    def test_fetch_no_distribution_certificate(self):
        for certs, types in (([], {}), (["C-DEV"], {"C-DEV": "DEVELOPMENT"})):
            self.setUp()
            self.identity([("P-D", "sis ci distribution", self.ago(240), "ACTIVE", certs, self.until(300))],
                          {c: {"certificateType": t} for c, t in types.items()})
            p, out = self.fetch()
            self.assertNotEqual(p.returncode, 0, "a profile with certificates %s was accepted" % certs)
            self.assertNotIn("SIGNING_CERTIFICATE_ID", p.stdout)

    def test_fetch_expired(self):
        for cert_exp, prof_exp, what in ((-1, 300, "certificate"), (300, -1, "profile"), (-0.1, 300, "certificate")):
            self.setUp()
            self.healthy(cert_exp, prof_exp)
            p, out = self.fetch()
            self.assertEqual(p.returncode, 1, "%s %s days: want exit 1, got %d" % (what, cert_exp, p.returncode))
            self.assertIn("the signing %s expired; rotate it (docs/DELIVERY.md)" % what, p.stdout + p.stderr)

    def test_fetch_expiry_warning(self):
        for cert_exp, prof_exp, want in (
                (10 + 1 / 24, 300, [("certificate", (10, 11))]),
                (300, 10 + 1 / 24, [("profile", (10, 11))]),
                (28.5, 28.5, [("certificate", (28, 29)), ("profile", (28, 29))]),
                (31.5, 31.5, []), (None, None, []), (300, None, []),
                # Under JST-9: 30 days and 4 hours is not < 30 days; a naive local "now" makes it 29.8.
                (30 + 4 / 24, 30 + 4 / 24, [])):
            self.setUp()
            self.healthy(cert_exp, prof_exp)
            p, out = self.fetch()
            self.assertEqual(p.returncode, 0, "cert %s / profile %s days: %s" % (cert_exp, prof_exp, p.stderr))
            got = self.warnings(p)
            self.assertEqual(sorted(w for w, _ in got), [w for w, _ in want], "cert %s / profile %s days: %s"
                             % (cert_exp, prof_exp, p.stdout + p.stderr))
            for (w, n), (_, ok) in zip(sorted(got), want):
                self.assertIn(int(n), ok, "%s: %s days" % (w, n))
            self.assertEqual(self.ids(p), ["SIGNING_CERTIFICATE_ID=C-D", "SIGNING_PROFILE_ID=P-D"])

    def test_fetch_date_forms(self):
        for form in ("Z", "+0000", "+00:00"):
            self.setUp()
            self.identity([("P-D", "sis ci distribution", self.ago(240, form), "ACTIVE", ["C-D"], self.until(10.5, form))],
                          {"C-D": {"expirationDate": self.until(-1, form)}})
            p, out = self.fetch()
            self.assertEqual(p.returncode, 1, "%s: an expired certificate passed" % form)

    def test_fetch_api_errors(self):
        for key, fault in ((("GET", "/v1/profiles"), 500), (("GET", "/v1/profiles"), 401),
                           (("GET", "/v1/profiles/P-D/certificates"), 500), (("GET", "/v1/profiles/P-D/certificates"), "drop")):
            self.setUp()
            self.healthy()
            self.srv.state["fail"][key] = fault
            p, out = self.fetch()
            self.assertNotEqual(p.returncode, 0, "%s on %s accepted" % (fault, key[1]))
            self.assertNotIn("SIGNING_CERTIFICATE_ID", p.stdout)
            self.assertNotIn("Traceback", p.stderr)

    def test_fetch_bad_usage(self):
        for args in (["fetch"], ["fetch", "sis ci distribution"], ["fetch", "sis ci distribution", "/tmp", "x"]):
            self.setUp()
            p = self.tool(*args)
            self.assertNotEqual(p.returncode, 0, "%s accepted" % args)
            self.assertFalse(self.reqs(), "%s made a request" % args)
            self.assertIn("fetch PROFILE_NAME OUT_DIR", p.stdout + p.stderr, "%s does not show the usage" % args)

    # ---- ensure: the share App ID and profiles, replaced only when they lack the App Group ----
    GROUPED = base64.b64encode(PROFILE_BYTES + b"<key>com.apple.security.application-groups</key><array>"
                               b"<string>group.com.esd.sis</string></array>").decode()
    UNGROUPED = base64.b64encode(PROFILE_BYTES + b"<key>aps-environment</key>").decode()
    SHARE, BASE = "sis ci distribution share", "sis ci distribution"

    def ensure_state(self, share_profile="ungrouped", base=True, base_certs=("C-D",), caps=("APP_GROUPS",),
                     share_bundle=True, created=None):
        """The team: the app's base profile P-D (grouped), the share profile P-S (missing / grouped / ungrouped),
        bundle ids; APP_GROUPS on the share App ID per caps. POST /v1/profiles answers with created content."""
        st = self.srv.state
        profiles = []
        if base:
            profiles.append(("P-D", self.BASE, self.ago(240), "ACTIVE", list(base_certs), self.until(300)))
        if share_profile:
            profiles.append(("P-S", self.SHARE, self.ago(100), "ACTIVE", ["C-D"], self.until(300)))
        self.identity(profiles)
        if base:
            st["pattrs"]["P-D"]["profileContent"] = self.GROUPED
        if share_profile:
            st["pattrs"]["P-S"]["profileContent"] = self.GROUPED if share_profile == "grouped" else self.UNGROUPED
        # Partial-match neighbours first: filter[identifier]=com.esd.sis returns them before the app.
        st["bundles"] = {"BID-WIDGET": "com.esd.sis.widget", "BID-OTHER": "com.other.app"}
        if share_bundle:
            st["bundles"]["BID-SHARE"] = "com.esd.sis.share"
            st["caps"]["BID-SHARE"] = list(caps)
        st["bundles"]["BID-APP"] = "com.esd.sis"
        st["caps"]["BID-APP"] = ["APP_GROUPS", "PUSH_NOTIFICATIONS"]
        st["prof_b64"] = created or self.GROUPED

    def ensure(self, *extra):
        return self.tool("ensure", *extra, "com.esd.sis.share", self.SHARE, self.BASE, TZ="JST-9")

    def deletes(self):
        return [r["path"] for r in self.reqs("DELETE")]

    def posts(self, path="/v1/profiles"):
        return [r for r in self.reqs("POST") if r["path"] == path]

    def cap_calls(self):
        return [r for r in self.reqs() if "bundleIdCapabilities" in r["path"] + json.dumps(r["query"])]

    def cert_lookups(self):
        return [r for r in self.reqs("GET") if re.fullmatch(r"/v1/(profiles/[^/]+/)?certificates", r["path"])]

    def test_ensure_no_base_profile(self):
        self.ensure_state(base=False)
        p = self.ensure()
        self.assertNotEqual(p.returncode, 0, "ensure passed with no base profile: %s" % p.stdout)
        self.assertEqual(self.deletes(), [], "a profile was deleted with no base profile to copy the certificate from")
        self.assertEqual(self.posts(), [])

    def test_ensure_no_distribution_certificate(self):
        for certs, over in (((), {}), (("C-X",), {"C-X": {"certificateType": "DEVELOPMENT"}})):
            self.setUp()
            self.ensure_state(base_certs=certs)
            for c, a in over.items():
                self.srv.state["cattrs"][c].update(a)
            p = self.ensure()
            self.assertNotEqual(p.returncode, 0, "ensure passed with base certificates %s" % (certs,))
            self.assertEqual(self.deletes(), [], "a profile was deleted with no distribution certificate (%s)" % (certs,))
            self.assertEqual(self.posts(), [])

    def test_ensure_good_profile_is_left_alone(self):
        self.ensure_state(share_profile="grouped")
        p = self.ensure()
        self.assertEqual(p.returncode, 0, p.stdout + p.stderr)
        self.assertEqual(self.deletes(), [], "a good profile was deleted")
        self.assertEqual(self.reqs("POST"), [], "a good profile caused a create")
        self.assertEqual(self.cap_calls(), [], "a good profile caused a capability call")

    def test_ensure_app_profile_not_confused_with_share_profile(self):
        # filter[name] matches partially: "sis ci distribution" also returns "sis ci distribution share".
        self.ensure_state(share_profile="grouped")
        self.srv.state["pattrs"]["P-D"]["profileContent"] = self.UNGROUPED
        p = self.tool("ensure", "com.esd.sis", self.BASE, self.BASE)
        self.assertEqual(p.returncode, 0, p.stdout + p.stderr)
        self.assertEqual(self.deletes(), ["/v1/profiles/P-D"],
                         "the app's own profile lacks the group; the share profile was taken for it, or deleted")
        self.assertEqual(self.posts()[0]["body"]["data"]["relationships"]["bundleId"]["data"]["id"], "BID-APP")

    def test_ensure_capability_missing_changes_nothing(self):
        for caps in ((), ("PUSH_NOTIFICATIONS",)):
            self.setUp()
            self.ensure_state(share_profile="ungrouped", caps=caps)
            p = self.ensure()
            self.assertNotEqual(p.returncode, 0, "capabilities %s: a profile without the App Group passed" % (caps,))
            self.assertIn("Nothing was changed", p.stdout + p.stderr)
            self.assertEqual(self.deletes(), [], "capabilities %s: the profile was deleted before the App ID can carry the group" % (caps,))
            self.assertEqual(self.cert_lookups(), [], "capabilities %s: certificates looked up" % (caps,))
            self.assertEqual(self.reqs("POST"), [], "capabilities %s: something was created" % (caps,))

    def test_ensure_replaces_ungrouped_profile_in_order(self):
        self.ensure_state(share_profile="ungrouped")
        p = self.ensure()
        self.assertEqual(p.returncode, 0, p.stdout + p.stderr)
        self.assertRegex(p.stdout, r"(?m)^SIGNING_CERTIFICATE_ID=C-D\b")
        self.assertEqual(self.deletes(), ["/v1/profiles/P-S"], "only the share profile may go, and no certificate")
        seq = [("cert", r["t"]) for r in self.cert_lookups()] + [("delete", r["t"]) for r in self.reqs("DELETE")] \
            + [("post", r["t"]) for r in self.posts()]
        kinds = [k for k, _ in sorted(seq, key=lambda x: x[1])]
        self.assertEqual([k for i, k in enumerate(kinds) if k not in kinds[:i]], ["cert", "delete", "post"], kinds)
        body = self.posts()[0]["body"]["data"]
        self.assertEqual(body["attributes"].get("name"), self.SHARE)
        self.assertEqual(body["attributes"].get("profileType"), "IOS_APP_STORE")
        self.assertEqual(body["relationships"]["bundleId"]["data"]["id"], "BID-SHARE")
        self.assertEqual([c["id"] for c in body["relationships"]["certificates"]["data"]], ["C-D"])

    def test_ensure_invalid_profile_with_group_is_replaced(self):
        # Apple invalidates a profile when its App ID changes; its content still names the group.
        self.ensure_state(share_profile="grouped")
        self.srv.state["pattrs"]["P-S"]["profileState"] = "INVALID"
        p = self.ensure()
        self.assertEqual(p.returncode, 0, p.stdout + p.stderr)
        self.assertEqual(self.deletes(), ["/v1/profiles/P-S"], "an INVALID profile was kept")
        self.assertEqual(len(self.posts()), 1)

    def test_ensure_missing_profile_is_created_without_delete(self):
        self.ensure_state(share_profile=None)
        p = self.ensure()
        self.assertEqual(p.returncode, 0, p.stdout + p.stderr)
        self.assertEqual(self.deletes(), [])
        self.assertEqual(len(self.posts()), 1)
        self.assertEqual(self.posts()[0]["body"]["data"]["relationships"]["bundleId"]["data"]["id"], "BID-SHARE")

    def test_ensure_cert_id_skips_lookup(self):
        self.ensure_state(share_profile="ungrouped", base=False)
        p = self.ensure("--cert-id", "C-GIVEN")
        self.assertEqual(p.returncode, 0, p.stdout + p.stderr)
        self.assertEqual(self.cert_lookups(), [], "--cert-id still looked the certificate up")
        self.assertFalse([r for r in self.reqs("GET") if r["query"].get("filter[name]") == [self.BASE]],
                         "--cert-id still looked the base profile up")
        self.assertEqual([c["id"] for c in self.posts()[0]["body"]["data"]["relationships"]["certificates"]["data"]],
                         ["C-GIVEN"])

    def test_ensure_retries_the_create_once(self):
        self.ensure_state(share_profile="ungrouped")
        self.srv.state["fail_next"] = {("POST", "/v1/profiles"): 1}
        p = self.ensure()
        self.assertEqual(p.returncode, 0, "one failed create was not retried: %s" % (p.stdout + p.stderr))
        self.assertEqual(len(self.posts()), 2)
        self.setUp()
        self.ensure_state(share_profile="ungrouped")
        self.srv.state["fail_next"] = {("POST", "/v1/profiles"): 5}
        p = self.ensure()
        self.assertNotEqual(p.returncode, 0, "two failed creates passed")
        self.assertEqual(len(self.posts()), 2, "the create must be tried exactly twice")
        # The profile is gone now: the certificate id is printed for a --cert-id recovery run.
        self.assertRegex(p.stdout, r"(?m)^SIGNING_CERTIFICATE_ID=C-D\b")
        self.assertNotIn("Traceback", p.stderr)

    def test_ensure_created_profile_without_group_fails(self):
        self.ensure_state(share_profile="ungrouped", created=self.UNGROUPED)
        p = self.ensure()
        self.assertNotEqual(p.returncode, 0, "a created profile without the App Group passed")

    def test_ensure_creates_missing_app_id(self):
        self.ensure_state(share_profile=None, share_bundle=False)
        p = self.ensure()
        made = self.posts("/v1/bundleIds")
        self.assertEqual(len(made), 1, "the missing App ID was not created: %s" % (p.stdout + p.stderr))
        a = made[0]["body"]["data"]["attributes"]
        self.assertEqual(a.get("identifier"), "com.esd.sis.share")
        self.assertEqual(a.get("platform"), "IOS")
        self.assertEqual(self.deletes(), [])

    def test_ensure_existing_app_id_not_recreated(self):
        # filter[identifier] matches partially: com.esd.sis is not com.esd.sis.share.
        self.ensure_state(share_profile="grouped")
        self.ensure()
        self.assertEqual(self.posts("/v1/bundleIds"), [])
        self.srv.state["requests"].clear()
        self.srv.state["bundles"].pop("BID-SHARE")
        self.srv.state["profiles"] = []
        p = self.ensure()
        self.assertEqual(len(self.posts("/v1/bundleIds")), 1,
                         "com.esd.sis.widget / com.esd.sis taken for com.esd.sis.share: %s" % (p.stdout + p.stderr))

    # ---- ensure --no-group: the notification extension's profile carries no App Group ----
    def ensure_ng(self):
        return self.tool("ensure", "--no-group", "com.esd.sis.share", self.SHARE, self.BASE, TZ="JST-9")

    def test_ensure_no_group_keeps_ungrouped_profile(self):
        self.ensure_state(share_profile="ungrouped", caps=())
        p = self.ensure_ng()
        self.assertEqual(p.returncode, 0, p.stdout + p.stderr)
        self.assertEqual(self.deletes(), [], "--no-group deleted a good profile for lacking the group")
        self.assertEqual(self.reqs("POST"), [], "--no-group recreated a good profile")

    def test_ensure_no_group_creates_missing_profile_without_app_groups(self):
        self.ensure_state(share_profile=None, caps=(), created=self.UNGROUPED)
        p = self.ensure_ng()
        self.assertEqual(p.returncode, 0, "--no-group refused a profile without the group: %s" % (p.stdout + p.stderr))
        self.assertNotIn("Nothing was changed", p.stdout + p.stderr)
        self.assertEqual(self.deletes(), [])
        self.assertEqual(len(self.posts()), 1, "the missing profile was not created")
        body = self.posts()[0]["body"]["data"]
        self.assertEqual(body["attributes"].get("name"), self.SHARE)
        self.assertEqual(body["relationships"]["bundleId"]["data"]["id"], "BID-SHARE")

    def test_ensure_no_group_replaces_invalid_profile(self):
        self.ensure_state(share_profile="ungrouped", caps=(), created=self.UNGROUPED)
        self.srv.state["pattrs"]["P-S"]["profileState"] = "INVALID"
        p = self.ensure_ng()
        self.assertEqual(p.returncode, 0, p.stdout + p.stderr)
        self.assertEqual(self.deletes(), ["/v1/profiles/P-S"], "an INVALID profile was kept under --no-group")
        self.assertEqual(len(self.posts()), 1)

    def test_ensure_no_group_creates_missing_app_id(self):
        self.ensure_state(share_profile=None, share_bundle=False, created=self.UNGROUPED)
        p = self.ensure_ng()
        self.assertEqual(len(self.posts("/v1/bundleIds")), 1, "the missing App ID was not created: %s" % (p.stdout + p.stderr))
        self.assertEqual(self.posts("/v1/bundleIds")[0]["body"]["data"]["attributes"].get("identifier"), "com.esd.sis.share")

    def test_ensure_group_is_still_the_default(self):
        # The same team as test_ensure_no_group_keeps_ungrouped_profile, without the flag: refused, nothing changed.
        self.ensure_state(share_profile="ungrouped", caps=())
        p = self.ensure()
        self.assertNotEqual(p.returncode, 0, "without --no-group a profile lacking the group passed")
        self.assertEqual(self.deletes(), [])
        self.assertEqual(self.reqs("POST"), [])

    def test_ensure_notify_app_id_name_is_alphanumeric(self):
        # Apple refuses App ID names with anything but letters, digits and spaces (409 seen on GitHub).
        for flags in (["--no-group"], []):
            self.setUp()
            self.ensure_state(share_profile=None, share_bundle=False, created=self.UNGROUPED)
            p = self.tool("ensure", *flags, "com.esd.sis.notify", self.SHARE, self.BASE, TZ="JST-9")
            made = self.posts("/v1/bundleIds")
            self.assertEqual(len(made), 1, "%s: the notify App ID was not created: %s" % (flags, p.stdout + p.stderr))
            a = made[0]["body"]["data"]["attributes"]
            self.assertRegex(a.get("name") or "", r"\ASIS [A-Za-z0-9 ]*\Z", "%s: App ID name %r" % (flags, a.get("name")))
            self.assertEqual(a.get("identifier"), "com.esd.sis.notify")
            self.assertNotIn("alphanumeric", p.stdout + p.stderr)

    def test_ensure_no_group_bad_usage(self):
        for args in (["ensure", "--no-group"], ["ensure", "--no-group", "com.esd.sis.share", self.SHARE]):
            self.setUp()
            p = self.tool(*args)
            self.assertNotEqual(p.returncode, 0, "%s accepted" % args)
            self.assertFalse(self.reqs(), "%s made a request" % args)

    def test_ensure_bad_usage(self):
        for args in (["ensure"], ["ensure", "com.esd.sis.share", self.SHARE], ["ensure", "--cert-id"],
                     ["ensure", "--cert-id", "X", "com.esd.sis.share", self.SHARE]):
            self.setUp()
            p = self.tool(*args)
            self.assertNotEqual(p.returncode, 0, "%s accepted" % args)
            self.assertFalse(self.reqs(), "%s made a request" % args)

    # ---- ensure --signin: the app's App ID and profile also carry Sign in with Apple ----
    SIGNIN = b"<key>com.apple.developer.applesignin</key><array><string>Default</string></array>"
    GROUPED_SIGNIN = base64.b64encode(PROFILE_BYTES + b"<key>com.apple.security.application-groups</key><array>"
                                      b"<string>group.com.esd.sis</string></array>" + SIGNIN).decode()

    def signin_state(self, has_cap=False, content=None, created=None):
        """As production runs it: ensure --signin com.esd.sis with the base profile as its own target (P-D)."""
        self.ensure_state(share_profile=None)
        st = self.srv.state
        st["caps"]["BID-APP"] = ["APP_GROUPS", "PUSH_NOTIFICATIONS"] + (["APPLE_ID_AUTH"] if has_cap else [])
        st["pattrs"]["P-D"]["profileContent"] = content or self.GROUPED
        st["prof_b64"] = created or self.GROUPED_SIGNIN

    def ensure_si(self):
        return self.tool("ensure", "--signin", "com.esd.sis", self.BASE, self.BASE, TZ="JST-9")

    def cap_posts(self):
        return self.posts("/v1/bundleIdCapabilities")

    def test_signin_enables_apple_id_auth_when_missing(self):
        self.signin_state(has_cap=False)
        p = self.ensure_si()
        self.assertEqual(p.returncode, 0, p.stdout + p.stderr)
        posts = self.cap_posts()
        self.assertEqual(len(posts), 1, "APPLE_ID_AUTH was not enabled (once)")
        d = posts[0]["body"]["data"]
        self.assertEqual(d.get("type"), "bundleIdCapabilities")
        self.assertEqual(d["attributes"].get("capabilityType"), "APPLE_ID_AUTH")
        self.assertEqual(d["relationships"]["bundleId"]["data"]["id"], "BID-APP",
                         "the capability went to another App ID (partial match)")
        self.assertIn("APPLE_ID_AUTH", self.srv.state["caps"]["BID-APP"])
        self.assertLess(posts[0]["t"], self.posts()[0]["t"], "the profile was created before the App ID had the capability")

    def test_signin_capability_present_is_not_posted_again(self):
        self.signin_state(has_cap=True, content=self.GROUPED_SIGNIN)
        p = self.ensure_si()
        self.assertEqual(p.returncode, 0, p.stdout + p.stderr)
        self.assertEqual(self.cap_posts(), [], "APPLE_ID_AUTH posted although enabled")
        self.assertEqual(self.deletes(), [], "a profile with the entitlement was deleted")
        self.assertEqual(self.posts(), [], "a profile with the entitlement was recreated")

    def test_signin_profile_without_entitlement_is_stale_and_replaced(self):
        self.signin_state(has_cap=True, content=self.GROUPED)
        p = self.ensure_si()
        self.assertEqual(p.returncode, 0, p.stdout + p.stderr)
        self.assertEqual(self.deletes(), ["/v1/profiles/P-D"], "the profile without Sign in with Apple was kept")
        self.assertEqual(len(self.posts()), 1)
        body = self.posts()[0]["body"]["data"]
        self.assertEqual(body["attributes"].get("name"), self.BASE)
        self.assertEqual(body["relationships"]["bundleId"]["data"]["id"], "BID-APP")
        self.assertEqual([c["id"] for c in body["relationships"]["certificates"]["data"]], ["C-D"],
                         "the certificate was not taken from the profile before it was deleted")
        self.assertRegex(p.stdout, r"(?m)^SIGNING_CERTIFICATE_ID=C-D\b")

    def test_signin_new_profile_still_without_entitlement_fails(self):
        self.signin_state(has_cap=False, content=self.GROUPED, created=self.GROUPED)
        p = self.ensure_si()
        self.assertNotEqual(p.returncode, 0, "a created profile without Sign in with Apple passed")
        self.assertNotIn("Traceback", p.stderr)

    def test_without_signin_the_entitlement_is_not_required(self):
        self.signin_state(has_cap=False, content=self.GROUPED)
        p = self.tool("ensure", "com.esd.sis", self.BASE, self.BASE, TZ="JST-9")
        self.assertEqual(p.returncode, 0, p.stdout + p.stderr)
        self.assertEqual(self.cap_posts(), [], "APPLE_ID_AUTH enabled without --signin")
        self.assertEqual(self.deletes(), [], "without --signin a grouped profile was replaced")

if __name__ == "__main__":
    unittest.main(verbosity=1)
