"""CI checks for ru-helium (Helium must be closed).

check.py [LAST_USED [ACTIVE_JSON [PICKER]]]
    The ru profile (created by the script, marked) is named "ru" and red, also
    after it has run; its certificate store holds exactly the Ministry root with
    the expected trust settings; a .ru site under that root loads in ru and in
    no other profile; no other profile has user certificates; Helium still opens
    the expected profile(s) and the picker setting is as expected.
check.py constraints
    Takes the trust settings the script wrote and applies them to a local test
    CA in a throwaway Helium folder, then checks with local HTTPS servers that
    names under .ru, .xn--p1ai and .su are accepted and .com, an IP address and a
    certificate that also names a .com host are rejected.
"""
import json, os, socket, sqlite3, ssl, subprocess, sys, tempfile, threading, http.server

UD = os.environ.get("HELIUM_USER_DATA_DIR") or os.path.expanduser("~/Library/Application Support/net.imput.helium")
BIN = "/Applications/Helium.app/Contents/MacOS/Helium"
HASH = "d26d2d0231b7c39f92cc738512ba54103519e4405d68b5bd703e9788ca8ecf31"
META = ("0a02080312790a032e72750a092e786e2d2d703161690a032e73750a0c7362657262616e6b2e636f"
        "6d0a107362657262616e6b2d6369622e636f6d0a077674622e636f6d0a0c616c666162616e6b2e63"
        "6f6d0a0d616c66612d62616e6b2e636f6d0a08627370622e636f6d0a086d6f65782e636f6d1a080a04c00002001020")
URL = "https://www.vtb.ru/"

def fetch(ud, profile, url, extra=()):
    """(page bytes, certificate error seen?) - a timeout or other failure counts as neither."""
    try:
        r = subprocess.run([BIN, "--headless=new", f"--user-data-dir={ud}", f"--profile-directory={profile}",
                            "--no-first-run", "--use-mock-keychain", "--enable-logging=stderr", "--v=0", *extra,
                            "--dump-dom", url], capture_output=True, timeout=90)
    except subprocess.TimeoutExpired:
        return b"", False
    # Only the requested page's own failure counts ("Page load failed").
    return r.stdout, b"Page load failed: net::ERR_CERT_" in r.stderr

def page(ud, profile, url, extra=()):
    return fetch(ud, profile, url, extra)[0]

def ru_meta():
    db = sqlite3.connect(os.path.join(UD, "ru", "ServerCertificate"))
    return db.execute("select lower(hex(trust_settings)) from certificates where sha256hash_hex=?", (HASH,)).fetchone()[0]

def check(expect_last, expect_active, expect_picker):
    fail = []
    ls = json.load(open(os.path.join(UD, "Local State")))
    prof = ls["profile"]; cache = prof["info_cache"]
    print("profiles:", {k: v.get("name") for k, v in cache.items()}, "last_used:", prof.get("last_used"),
          "last_active:", prof.get("last_active_profiles"), "picker:", prof.get("show_picker_on_startup"))
    if prof.get("last_used") != expect_last: fail.append(f"last_used {prof.get('last_used')} != {expect_last}")
    if prof.get("last_active_profiles") != expect_active: fail.append(f"last_active {prof.get('last_active_profiles')} != {expect_active}")
    if prof.get("show_picker_on_startup") != expect_picker: fail.append(f"picker {prof.get('show_picker_on_startup')} != {expect_picker}")
    ru = [k for k, v in cache.items() if v.get("name") == "ru"]
    if ru != ["ru"]: fail.append(f"expected one ru profile in folder ru, got {ru}")
    if not os.path.exists(os.path.join(UD, "ru", ".ru-helium")): fail.append("marker missing")
    for k in cache:
        db = os.path.join(UD, k, "ServerCertificate")
        rows = sqlite3.connect(db).execute("select sha256hash_hex, lower(hex(trust_settings)) from certificates").fetchall() if os.path.exists(db) else []
        body, certerr = fetch(UD, k, URL)
        n = len(body)
        print(f"{k}: name={cache[k].get('name')} cert rows={rows} {URL} -> {n} bytes, certificate error: {certerr}")
        if k == "ru":
            if rows != [(HASH, META)]: fail.append(f"ru certificate store unexpected: {rows}")
            if n <= 1000 or certerr: fail.append(f"ru: {URL} did not load")
        else:
            if rows: fail.append(f"{k} has user certificates: {rows}")
            if n > 0 or not certerr: fail.append(f"{k}: {URL} not rejected with a certificate error")
    # Colour, checked after ru has run (Helium resets it to grey without a theme).
    th = json.load(open(os.path.join(UD, "ru", "Preferences"))).get("browser", {}).get("theme", {})
    ext = json.load(open(os.path.join(UD, "ru", "Preferences"))).get("extensions", {}).get("theme", {})
    hl = json.load(open(os.path.join(UD, "Local State")))["profile"]["info_cache"]["ru"].get("profile_highlight_color")
    print("ru colour:", th.get("user_color2"), "grayscale:", th.get("is_grayscale2"), "theme id:", ext.get("id"), "highlight:", hl)
    if th.get("user_color2") != -2937041 or th.get("is_grayscale2") is not False or ext.get("id") != "user_color_theme_id":
        fail.append("ru colour not kept")
    if hl in (None, -1): fail.append("profile menu colour not red")
    # Probing changed what Helium opens; put the expected values back.
    ls = json.load(open(os.path.join(UD, "Local State")))
    ls["profile"]["last_used"] = expect_last; ls["profile"]["last_active_profiles"] = expect_active
    json.dump(ls, open(os.path.join(UD, "Local State"), "w"))
    return fail

def sh(*a): subprocess.run(a, check=True, capture_output=True)

def constraints():
    fail = []
    meta = ru_meta()
    w = tempfile.mkdtemp()
    p = lambda n: os.path.join(w, n)
    sh("openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "30", "-subj", "/CN=Test Root",
       "-addext", "basicConstraints=critical,CA:TRUE", "-addext", "keyUsage=critical,keyCertSign,cRLSign",
       "-keyout", p("ca.key"), "-out", p("ca.pem"))
    cases = {"test.ru": ("DNS:test.ru", True), "test.xn--p1ai": ("DNS:test.xn--p1ai", True), "test.su": ("DNS:test.su", True),
             "www.sberbank.com": ("DNS:www.sberbank.com", True), "moex.com": ("DNS:moex.com", True),
             "test.com": ("DNS:test.com", False), "notsberbank.com": ("DNS:notsberbank.com", False),
             "sberbank.com.example.org": ("DNS:sberbank.com.example.org", False), "127.0.0.1": ("IP:127.0.0.1", False),
             "mixed.ru": ("DNS:mixed.ru,DNS:evil.com", False)}
    servers = []
    for i, (host, (san, ok)) in enumerate(cases.items()):
        sh("openssl", "req", "-newkey", "rsa:2048", "-nodes", "-subj", f"/CN={host}", "-keyout", p(f"{i}.key"), "-out", p(f"{i}.csr"))
        open(p(f"{i}.ext"), "w").write(f"subjectAltName={san}\nextendedKeyUsage=serverAuth\nbasicConstraints=CA:FALSE\n")
        sh("openssl", "x509", "-req", "-in", p(f"{i}.csr"), "-CA", p("ca.pem"), "-CAkey", p("ca.key"), "-CAcreateserial",
           "-days", "30", "-extfile", p(f"{i}.ext"), "-out", p(f"{i}.pem"))
        class H(http.server.BaseHTTPRequestHandler):
            body = f"OK-{host}".encode()
            def do_GET(self):
                self.send_response(200); self.send_header("Content-Type", "text/html"); self.end_headers()
                self.wfile.write(b"<html><body>" + self.body + b"</body></html>")
            def log_message(self, *a): pass
        srv = http.server.HTTPServer(("127.0.0.1", 0), H)
        ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER); ctx.load_cert_chain(p(f"{i}.pem"), p(f"{i}.key"))
        srv.socket = ctx.wrap_socket(srv.socket, server_side=True)
        threading.Thread(target=srv.serve_forever, daemon=True).start()
        servers.append((host, ok, srv.server_address[1]))
    ud = p("ud")
    page(ud, "t", "about:blank")
    der = subprocess.run(["openssl", "x509", "-in", p("ca.pem"), "-outform", "der"], capture_output=True, check=True).stdout
    import hashlib
    db = sqlite3.connect(os.path.join(ud, "t", "ServerCertificate"))
    db.execute("insert into certificates values (?,?,?)", (hashlib.sha256(der).hexdigest(), der, bytes.fromhex(meta)))
    db.commit(); db.close()
    for host, ok, port in servers:
        out, certerr = fetch(ud, "t", f"https://{host}:{port}/", ["--host-resolver-rules=MAP * 127.0.0.1"])
        loaded = f"OK-{host}".encode() in out
        result = "accepted" if loaded else ("rejected (certificate error)" if certerr else "FAILED without a certificate error")
        print(f"{host} (expected {'accepted' if ok else 'rejected'}): {result}")
        if ok and not loaded: fail.append(f"{host}: expected accepted")
        if not ok and (loaded or not certerr): fail.append(f"{host}: expected a certificate rejection")
    return fail

if len(sys.argv) > 1 and sys.argv[1] == "constraints":
    fail = constraints()
else:
    a = sys.argv[1:]
    fail = check(a[0] if a else "Default", json.loads(a[1]) if len(a) > 1 else ["Default"],
                 json.loads(a[2]) if len(a) > 2 else False)
sys.exit("FAIL: " + "; ".join(fail) if fail else 0)
