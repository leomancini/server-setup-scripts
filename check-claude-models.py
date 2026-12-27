#!/usr/bin/env python3
"""Emails when an app uses a Claude model that is being retired.

Compares the model IDs in the code on this server, and in the GitHub org's
repos, with Anthropic's retirement list. Sends nothing when all is well.

  check-claude-models.py            check, and email if something needs doing
  check-claude-models.py --dry-run  check and print, never email
  check-claude-models.py --test     check, and email the result either way

Settings are in ~/.config/check-claude-models.env (not in git): TO, FROM,
GITHUB_ORG, and MAIL_ENV, the .env file holding the Mailgun settings.
"""
import base64, json, os, re, subprocess, sys, time, urllib.parse, urllib.request

HOME = os.path.expanduser("~")
LIST_URL = "https://platform.claude.com/docs/en/about-claude/model-deprecations"
FOLDERS = ["services", "react-apps", "full-stack-apps", "domains"]
SKIP = ["node_modules", ".git", "build", "dist", ".next", "vendor"]
TYPES = ["js", "mjs", "cjs", "jsx", "ts", "tsx", "php", "py", "sh"]
# Only IDs in quotes, so mentions in comments don't count.
MODEL = r"""["'`](claude-(?:(?:opus|sonnet|haiku|fable|mythos)-[0-9][a-z0-9.-]*|[23][a-z0-9.-]*|instant[a-z0-9.-]*))["'`]"""


def read_env(path):
    values = {}
    for line in open(path):
        name, eq, value = line.strip().partition("=")
        if eq and not name.startswith("#"):
            values[name.strip()] = value.strip().strip("\"'")
    return values


def run(*command):
    result = subprocess.run(command, capture_output=True, text=True, timeout=300)
    if result.returncode:
        raise RuntimeError(f"{command[0]} failed: {result.stderr.strip()[:300]}")
    return result.stdout


def retirement_list():
    request = urllib.request.Request(LIST_URL + ".md", headers={"User-Agent": "model-check/1.0"})
    page = urllib.request.urlopen(request, timeout=30).read().decode()
    rows = re.findall(r"^\| *`?(claude-[a-z0-9.-]+)`? *\| *(\w+) *\| *([^|]*?) *\| *([^|]*?) *\|", page, re.M)
    models = {model: (state, date) for model, state, _, date in rows if state in ("Active", "Legacy", "Deprecated", "Retired")}
    if len(models) < 10:
        raise RuntimeError("Anthropic's retirement list couldn't be read; the page may have changed")
    return models


def used_here():
    found = set()
    for folder in FOLDERS:
        for place, folders, files in os.walk(f"{HOME}/{folder}"):
            folders[:] = [name for name in folders if name not in SKIP]
            for name in files:
                path = f"{place}/{name}"
                if name.rsplit(".", 1)[-1] not in TYPES or name.endswith(".min.js"):
                    continue
                try:
                    if os.path.getsize(path) > 1_000_000:
                        continue
                    code = open(path, errors="replace").read()
                except OSError:
                    continue
                found |= {(model, path.replace(HOME + "/", "")) for model in re.findall(MODEL, code)}
    return found


def used_on_github(org):
    files = set()
    for family in ("claude-opus", "claude-sonnet", "claude-haiku", "claude-fable", "claude-3"):
        hits = json.loads(run("gh", "search", "code", family, "--owner", org, "-L", "100", "--json", "repository,path"))
        files |= {(hit["repository"]["nameWithOwner"], hit["path"]) for hit in hits}
        time.sleep(7)  # GitHub allows 10 code searches a minute
    found = set()
    for repo, path in files:
        if path.rsplit(".", 1)[-1] not in TYPES:
            continue
        reply = json.loads(run("gh", "api", f"repos/{repo}/contents/{urllib.parse.quote(path)}"))
        code = base64.b64decode(reply["content"]).decode(errors="replace")
        found |= {(model, f"{repo}/{path}") for model in re.findall(MODEL, code)}
    return found


def check(settings):
    models = retirement_list()
    here, github = used_here(), used_on_github(settings["GITHUB_ORG"])
    if not here or not github:
        raise RuntimeError("no Claude models were found on " + ("GitHub" if here else "this server") + ", which can't be right")
    problems, fine = {}, set()
    for model, place in sorted(here | github):
        full = next((name for name in models if name == model or re.fullmatch(re.escape(model) + r"-\d{8}", name)), None)
        state, date = models.get(full, ("Not on Anthropic's list", ""))
        if state in ("Active", "Legacy"):
            fine.add(model)
        else:
            when = {"Deprecated": f"It stops working on {date}.", "Retired": f"It stopped working on {date}."}.get(state, "It isn't on Anthropic's list.")
            problems.setdefault(f"{model}: {when} It's used in:", []).append(place)
    return problems, sorted(fine)


def send(settings, subject, text):
    mail = read_env(os.path.expanduser(settings["MAIL_ENV"]))
    fields = {"from": settings["FROM"], "to": settings["TO"], "subject": subject, "text": text}
    request = urllib.request.Request(
        f"https://api.mailgun.net/v3/{mail['MAILGUN_DOMAIN']}/messages",
        data=urllib.parse.urlencode(fields).encode(),
        headers={"Authorization": "Basic " + base64.b64encode(f"api:{mail['MAILGUN_API_KEY']}".encode()).decode()},
    )
    urllib.request.urlopen(request, timeout=30).read()


def main():
    settings = read_env(f"{HOME}/.config/check-claude-models.env")
    mode = sys.argv[1] if len(sys.argv) > 1 else ""
    try:
        problems, fine = check(settings)
    except Exception as error:
        subject, text = "The Claude model check didn't work", f"This month's check failed, so none of your apps were checked. The error was:\n\n{error}"
        failed = True
    else:
        failed = False
        ok = "These models are in use and don't need changing: " + ", ".join(fine) + "."
        if problems:
            subject = "Some of your apps need a new Claude model"
            text = "Anthropic is retiring some of the Claude models your apps use, or no longer lists them. These need changing:\n\n"
            text += "\n\n".join(f"{title}\n" + "\n".join(f"- {place}" for place in places) for title, places in problems.items())
            text += f"\n\nAsk Claude Code to move these to a current model.\n\n{ok}"
        else:
            subject, text = "Your Claude models are all fine", "None of the Claude models your apps use are being retired.\n\n" + ok
    text += f"\n\nAnthropic's retirement list: {LIST_URL}"
    print(subject + "\n\n" + text)
    if mode != "--dry-run" and (failed or problems or mode == "--test"):
        send(settings, subject, text)
        print("\nemailed")
    return 1 if failed else 0


sys.exit(main())
