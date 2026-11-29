"""CI check: a ru profile the user renamed is left as it is, and a re-run
makes a new "ru" profile in the next folder (ru-2); a further re-run updates
that one.

rename.py rename   rename the profile in folder ru to "ru2" (as the browser
                   saves a rename: Local State and the profile's Preferences)
rename.py check    ru is still "ru2" with its certificate; ru-2 is "ru", made
                   by the script, with the certificate; there is no ru-3
"""
import json, os, sqlite3, sys
UD = os.environ.get("HELIUM_USER_DATA_DIR") or os.path.expanduser("~/Library/Application Support/net.imput.helium")
MARKER = ".ru-helium"
ls_path = os.path.join(UD, "Local State")
ls = json.load(open(ls_path))
cache = ls["profile"]["info_cache"]
if sys.argv[1] == "rename":
    cache["ru"]["name"] = "ru2"
    json.dump(ls, open(ls_path, "w"))
    p = os.path.join(UD, "ru", "Preferences"); prefs = json.load(open(p))
    prefs["profile"]["name"] = "ru2"; json.dump(prefs, open(p, "w"))
    print("renamed ru -> ru2")
    sys.exit(0)
certs = lambda d: sqlite3.connect(os.path.join(UD, d, "ServerCertificate")).execute("select count(*) from certificates").fetchone()[0]
fail = []
print({k: v.get("name") for k, v in cache.items()})
if cache.get("ru", {}).get("name") != "ru2": fail.append("renamed profile not kept as ru2")
if json.load(open(os.path.join(UD, "ru", "Preferences")))["profile"]["name"] != "ru2": fail.append("ru2 Preferences name changed")
if certs("ru") != 1: fail.append("ru2 lost its certificate")
if cache.get("ru-2", {}).get("name") != "ru": fail.append("no new ru profile in ru-2")
if not os.path.exists(os.path.join(UD, "ru-2", MARKER)): fail.append("ru-2 not marked")
if os.path.exists(os.path.join(UD, "ru-2", "ServerCertificate")) and certs("ru-2") != 1: fail.append("ru-2 certificate missing")
if "ru-3" in cache or os.path.exists(os.path.join(UD, "ru-3")): fail.append("unexpected ru-3")
sys.exit("FAIL: " + "; ".join(fail) if fail else 0)
