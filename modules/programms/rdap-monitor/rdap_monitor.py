"""Daily RDAP watch on one .ch domain; alerts by email when it changes.

.ch RDAP has no expiry date, so the signal is the status: a domain that is
not renewed leaves "active" and sits in SWITCH's 40-day quarantine before it
is released, and a released one answers 404.

    rdap-monitor --domain D --state FILE --baseline JSON   one check
    rdap-monitor --test                                     mocked scenarios
"""

import argparse
import datetime as dt
import json
import os
import smtplib
import ssl
import sys
import tempfile
import urllib.error
import urllib.parse
import urllib.request
from email.message import EmailMessage

TIMEOUT = 15
USER_AGENT = "rdap-monitor/1.0"
HEALTH_AFTER = 3  # consecutive failed runs before a health warning
MIN_GAP_DAYS = 7  # at most one email per this many days


# --- fetch and parse -------------------------------------------------------


def fetch(domain):
    """Return (http_code, body); code None means a network error."""
    url = f"https://rdap.nic.ch/domain/{urllib.parse.quote(domain)}"
    req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    try:
        with urllib.request.urlopen(req, timeout=TIMEOUT) as r:
            return r.status, r.read()
    except urllib.error.HTTPError as e:
        return e.code, b""
    except OSError as e:  # URLError, timeout, DNS, TLS
        return None, str(e).encode()


def registrar_name(rdap):
    for ent in rdap.get("entities", []):
        if "registrar" in ent.get("roles", []):
            props = ent.get("vcardArray", [None, []])[1]
            vals = {p[0]: p[3] for p in props if len(p) >= 4}
            return vals.get("org") or vals.get("fn")
    return None


def classify(code, body):
    """Map one HTTP outcome to ("ok", observation) | ("gone",) | ("error", why)."""
    if code == 404:
        return ("gone",)
    if code != 200:
        why = "network error: " + body.decode(errors="replace") if code is None else f"HTTP {code}"
        return ("error", why)
    try:
        rdap = json.loads(body)
        return ("ok", {
            "status": sorted(rdap.get("status", [])),
            "registrar": registrar_name(rdap),
            "nameservers": sorted(ns["ldhName"].lower() for ns in rdap.get("nameservers", [])),
        })
    except (ValueError, KeyError, TypeError, IndexError) as e:
        return ("error", f"unparseable 200 response: {e!r}")


# --- the state machine -----------------------------------------------------
# Pure: (previous state, outcome) -> (new state, alerts). An alert is
# (priority, text), priority one of "high", "health", "info". step() finds
# changes; run() decides when they are mailed.


def step(domain, prev, outcome):
    alerts = []
    kind = outcome[0]

    if kind == "error":
        n = prev["failures"] + 1
        if n == HEALTH_AFTER:
            alerts.append(("health", f"RDAP check for {domain} has failed {n} runs in a row "
                                     f"(last: {outcome[1]}). Not a domain drop; the check itself is blind."))
        return {**prev, "failures": n}, alerts

    if prev["failures"] >= HEALTH_AFTER:
        alerts.append(("info", f"RDAP check for {domain} works again after {prev['failures']} failed runs."))

    if kind == "gone":
        if prev["present"]:
            alerts.append(("high", f"{domain} is no longer in RDAP (HTTP 404). "
                                   "It has been released and may be free to register."))
        return {**prev, "present": False, "failures": 0}, alerts

    obs = outcome[1]
    new = {**obs, "present": True, "failures": 0}
    bad = obs["status"] != ["active"]
    if not prev["present"]:
        alerts.append(("high" if bad else "info",
                       f"{domain} is back in RDAP: status {obs['status']}, registrar "
                       f"{obs['registrar']}, nameservers {obs['nameservers']}."))
        return new, alerts
    if obs["status"] != prev["status"]:
        if bad:
            alerts.append(("high", f"{domain} status is now {obs['status']} (was {prev['status']}). "
                                   "It may have entered SWITCH's 40-day quarantine."))
        else:
            alerts.append(("info", f"{domain} status is back to {obs['status']} (was {prev['status']})."))
    if obs["registrar"] != prev["registrar"]:
        alerts.append(("info", f"{domain} registrar changed: {prev['registrar']} -> {obs['registrar']}."))
    if obs["nameservers"] != prev["nameservers"]:
        alerts.append(("info", f"{domain} nameservers changed: {prev['nameservers']} -> {obs['nameservers']}."))
    return new, alerts


# --- side effects ----------------------------------------------------------

RANK = {"high": 0, "health": 1, "info": 2}


def load(path, baseline):
    try:
        with open(path) as f:
            return json.load(f)
    except FileNotFoundError:
        return {**baseline, "present": True, "failures": 0}


def save(path, state):
    # Write-then-rename, so a crash mid-write never leaves half a file.
    d = os.path.dirname(path) or "."
    fd, tmp = tempfile.mkstemp(dir=d, prefix=".state-")
    with os.fdopen(fd, "w") as f:
        json.dump(state, f, indent=2, sort_keys=True)
    os.replace(tmp, path)


def standing_problem(domain, state):
    """A reminder for a problem that is still there, or None."""
    if not state["present"]:
        return ("high", f"Reminder: {domain} is still not in RDAP (HTTP 404). It may be free to register.")
    if state["status"] != ["active"]:
        return ("high", f"Reminder: {domain} status is still {state['status']}. "
                        "It may be in SWITCH's 40-day quarantine.")
    if state["failures"] >= HEALTH_AFTER:
        return ("health", f"Reminder: the RDAP check for {domain} has now failed {state['failures']} runs in a row.")
    return None


def email(priority, lines):
    """Send one digest by SMTP. Credentials come from systemd LoadCredential."""
    creds = os.environ["CREDENTIALS_DIRECTORY"]
    # The assistant's KEY=value bundle; we need SMTP_FROM and SMTP_PASSWORD.
    smtp = dict(line.split("=", 1) for line in
                open(os.path.join(creds, "smtp.env")).read().splitlines() if "=" in line)
    to = open(os.path.join(creds, "mail-to")).read().strip()

    msg = EmailMessage()
    msg["From"] = smtp["SMTP_FROM"]
    msg["To"] = to
    msg["Subject"] = f"[rdap-monitor {priority.upper()}] {lines[0][1][:80]}"
    if priority == "high":
        msg["X-Priority"] = "1"
        msg["Importance"] = "high"
    body = "\n".join(f"{day} [{p}] {t}" for day, p, t in lines)
    msg.set_content(body + f"\n\nAt most one email per {MIN_GAP_DAYS} days; "
                           "changes in between wait for the next one.\nSource: https://rdap.nic.ch\n")
    with smtplib.SMTP_SSL(os.environ["SMTP_HOST"], int(os.environ["SMTP_PORT"]),
                          timeout=TIMEOUT, context=ssl.create_default_context()) as s:
        s.login(smtp["SMTP_FROM"], smtp["SMTP_PASSWORD"])
        s.send_message(msg)


def run(domain, state_path, baseline, today=None, get=fetch, notify=email):
    """One daily check. Returns the lines mailed, or [] when nothing was sent."""
    today = today or dt.date.today()
    prev = load(state_path, baseline)
    outcome = classify(*get(domain))
    new, alerts = step(domain, prev, outcome)
    print(f"{domain}: {outcome[0]} {outcome[1] if len(outcome) > 1 else ''}; failures={new['failures']}")

    pending = prev.get("pending", []) + [[today.isoformat(), p, t] for p, t in alerts]
    last = prev.get("last_sent")
    due = last is None or (today - dt.date.fromisoformat(last)).days >= MIN_GAP_DAYS
    if due and not pending:
        reminder = standing_problem(domain, new)
        if reminder:
            pending = [[today.isoformat(), *reminder]]
    new["pending"], new["last_sent"] = pending, last

    for line in pending:
        print("pending " + " ".join(line))
    if not (due and pending):
        save(state_path, new)
        return []

    pending = sorted(pending, key=lambda x: RANK[x[1]])
    try:
        notify(pending[0][1], pending)
    finally:
        # On failure the queue is kept and last_sent unchanged, so the next
        # run tries again; the exception still fails the unit.
        save(state_path, new)
    new["pending"], new["last_sent"] = [], today.isoformat()
    save(state_path, new)
    return pending


# --- --test ----------------------------------------------------------------


def rdap_body(status, ns=("ns25.kreativmedia.ch", "ns26.kreativmedia.ch"), org="Infomaniak Network SA"):
    return json.dumps({
        "status": status,
        "entities": [{"roles": ["registrar"], "vcardArray": ["vcard", [
            ["version", {}, "text", "4.0"], ["org", {}, "text", org]]]}],
        "nameservers": [{"ldhName": n} for n in reversed(ns)],  # unsorted on purpose
    }).encode()


def self_test():
    baseline = {"status": ["active"], "registrar": "Infomaniak Network SA",
                "nameservers": ["ns25.kreativmedia.ch", "ns26.kreativmedia.ch"]}
    new_ns = ("a.ns.example", "b.ns.example")
    # (day, mocked (code, body), priorities in the email sent that day or None, failures)
    cases = [
        (0, (200, rdap_body(["active"])), None, 0),                   # matches baseline: quiet
        (1, (200, rdap_body(["inactive"])), ["high"], 0),             # first alert: mailed at once
        (2, (200, rdap_body(["inactive"])), None, 0),                 # same state: deduplicated
        (3, (404, b""), None, 0),                                     # new high alert, held (2 days)
        (4, (404, b""), None, 0),                                     # same state
        (5, (500, b""), None, 1),
        (6, (429, b""), None, 2),
        (7, (None, b"timed out"), None, 3),                           # health warning, held
        (8, (503, b""), ["high", "health"], 4),                       # day 1 + 7: one digest of both
        (9, (200, rdap_body(["active"], ns=new_ns)), None, 0),        # back + recovered, held
        (10, (200, rdap_body(["active"], ns=new_ns)), None, 0),
        (11, (200, rdap_body(["active"], ns=new_ns, org="Other AG")), None, 0),
        (15, (200, b"<html>"), ["info", "info", "info"], 1),         # garbage = failure; digest sent
        (16, (200, rdap_body(["active"], ns=new_ns, org="Other AG")), None, 0),
        (22, (200, rdap_body(["active"], ns=new_ns, org="Other AG")), None, 0),  # healthy: no reminder
        (23, (404, b""), ["high"], 0),                                # gap > 7 days: mailed at once
        (24, (404, b""), None, 0),
        (30, (404, b""), ["high"], 0),                                # weekly reminder while gone
        (31, (404, b""), None, 0),
    ]
    ok = True
    sent_days = []
    with tempfile.TemporaryDirectory() as d:
        path = os.path.join(d, "state.json")
        start = dt.date(2027, 1, 1)
        for day, resp, want, want_fail in cases:
            fired = []
            run("joehr.ch", path, baseline, today=start + dt.timedelta(day),
                get=lambda _d, r=resp: r, notify=lambda p, lines: fired.append([x[1] for x in lines]))
            got = fired[0] if fired else None
            failures = load(path, baseline)["failures"]
            good = got == want and len(fired) <= 1 and failures == want_fail
            if fired:
                sent_days.append(day)
            ok &= good
            print(f"{'PASS' if good else 'FAIL'}  day {day:2}: code={resp[0]} email={got} failures={failures}")

        gaps = [b - a for a, b in zip(sent_days, sent_days[1:])]
        good = all(g >= MIN_GAP_DAYS for g in gaps)
        ok &= good
        print(f"{'PASS' if good else 'FAIL'}  emails on days {sent_days}, gaps {gaps}, all >= {MIN_GAP_DAYS}")

        # A failing hook keeps the queue and last_sent, so the next run retries.
        before = load(path, baseline)

        def broken(_p, _lines):
            raise OSError("smtp down")
        try:
            run("joehr.ch", path, baseline, today=start + dt.timedelta(40),
                get=lambda _d: (200, rdap_body(["active"])), notify=broken)
            good = False
        except OSError:
            after = load(path, baseline)
            good = after["last_sent"] == before["last_sent"] and len(after["pending"]) == 1
        ok &= good
        print(f"{'PASS' if good else 'FAIL'}  hook failure keeps the queue for the next run")

    print("all passed" if ok else "FAILURES")
    return 0 if ok else 1


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--test", action="store_true")
    ap.add_argument("--domain")
    ap.add_argument("--state")
    ap.add_argument("--baseline", help="JSON {status, registrar, nameservers}, used when there is no state yet")
    a = ap.parse_args()
    if a.test:
        return self_test()
    if not (a.domain and a.state and a.baseline):
        ap.error("--domain, --state and --baseline are required")
    run(a.domain, a.state, json.loads(a.baseline))
    return 0


if __name__ == "__main__":
    sys.exit(main())
