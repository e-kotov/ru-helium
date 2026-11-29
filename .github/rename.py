"""CI checks for re-runs (Helium must be closed).

rename.py rename    rename the profile in folder ru to "ru2" (as the browser
                    saves a rename: Local State and the profile's Preferences)
                    and give its certificate the allowed sites of an older
                    version, as if installed before the update
rename.py updated   ru is still "ru2", now with the current allowed sites; no
                    new profile was made (a re-run without an answer only updates)
rename.py check     as updated, and ru-2 is "ru", made by the script, with the
                    certificate; there is no ru-3
rename.py named NAME FOLDER
                    the profile in FOLDER is still called NAME, holds exactly
                    the certificate with the current allowed sites, and was not
                    marked as made by the script
"""
import json, os, sqlite3, sys
UD = os.environ.get("HELIUM_USER_DATA_DIR") or os.path.expanduser("~/Library/Application Support/net.imput.helium")
MARKER = ".ru-helium"
HASH = "d26d2d0231b7c39f92cc738512ba54103519e4405d68b5bd703e9788ca8ecf31"
OLD_META = "0a020803121f0a032e72750a092e786e2d2d703161690a032e73751a080a04c00002001020"
_src = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "check.py")).read().split("META = (")[1].split(")")[0]
META = "".join(x.strip().strip('"') for x in _src.split("\n"))
ls_path = os.path.join(UD, "Local State")
ls = json.load(open(ls_path))
cache = ls["profile"]["info_cache"]
db = lambda d: sqlite3.connect(os.path.join(UD, d, "ServerCertificate"))
rows = lambda d: db(d).execute("select sha256hash_hex, lower(hex(trust_settings)) from certificates").fetchall()
cmd = sys.argv[1]
if cmd == "rename":
    cache["ru"]["name"] = "ru2"
    json.dump(ls, open(ls_path, "w"))
    p = os.path.join(UD, "ru", "Preferences"); prefs = json.load(open(p))
    prefs["profile"]["name"] = "ru2"; json.dump(prefs, open(p, "w"))
    c = db("ru"); c.execute("update certificates set trust_settings = ? where sha256hash_hex = ?", (bytes.fromhex(OLD_META), HASH)); c.commit()
    print("renamed ru -> ru2, allowed sites set to the old list")
    sys.exit(0)
fail = []
print({k: v.get("name") for k, v in cache.items()})
if cmd == "named":
    name, folder = sys.argv[2], sys.argv[3]
    if cache.get(folder, {}).get("name") != name: fail.append(f"{folder} renamed")
    if rows(folder) != [(HASH, META)]: fail.append(f"{folder} certificates: {rows(folder)}")
    if os.path.exists(os.path.join(UD, folder, MARKER)): fail.append(f"{folder} was marked")
    sys.exit("FAIL: " + "; ".join(fail) if fail else 0)
if cache.get("ru", {}).get("name") != "ru2": fail.append("renamed profile not kept as ru2")
if json.load(open(os.path.join(UD, "ru", "Preferences")))["profile"]["name"] != "ru2": fail.append("ru2 Preferences name changed")
if rows("ru") != [(HASH, META)]: fail.append(f"ru2 certificate not updated: {rows('ru')}")
if cmd == "updated":
    if "ru-2" in cache or os.path.exists(os.path.join(UD, "ru-2")): fail.append("a new profile was made without asking")
else:
    if cache.get("ru-2", {}).get("name") != "ru": fail.append("no new ru profile in ru-2")
    if not os.path.exists(os.path.join(UD, "ru-2", MARKER)): fail.append("ru-2 not marked")
    if os.path.exists(os.path.join(UD, "ru-2", "ServerCertificate")) and rows("ru-2") != [(HASH, META)]: fail.append("ru-2 certificate missing")
    if "ru-3" in cache or os.path.exists(os.path.join(UD, "ru-3")): fail.append("unexpected ru-3")
sys.exit("FAIL: " + "; ".join(fail) if fail else 0)
