#!/usr/bin/env python3
"""Emails if this month's server backup to Google Drive hasn't finished.

A Mac makes the backups and notes each finished one here, in
~/.config/server-backup-last. This runs on the server so that it still
notices when the Mac is off.

  check-server-backups.py         check, and email if it's missing
  check-server-backups.py --test  email the result either way

Uses the TO, FROM and MAIL_ENV settings in ~/.config/check-claude-models.env.
"""
import base64, datetime, os, sys, urllib.parse, urllib.request

HOME = os.path.expanduser("~")


def read_env(path):
    values = {}
    for line in open(os.path.expanduser(path)):
        name, eq, value = line.strip().partition("=")
        if eq and not name.startswith("#"):
            values[name.strip()] = value.strip().strip("\"'")
    return values


def send(subject, text):
    settings = read_env("~/.config/check-claude-models.env")
    mail = read_env(settings["MAIL_ENV"])
    fields = {"from": settings["FROM"], "to": settings["TO"], "subject": subject, "text": text}
    request = urllib.request.Request(
        f"https://api.mailgun.net/v3/{mail['MAILGUN_DOMAIN']}/messages",
        data=urllib.parse.urlencode(fields).encode(),
        headers={"Authorization": "Basic " + base64.b64encode(f"api:{mail['MAILGUN_API_KEY']}".encode()).decode()},
    )
    urllib.request.urlopen(request, timeout=30).read()


try:
    last = datetime.date.fromisoformat(open(f"{HOME}/.config/server-backup-last").read().strip())
except (OSError, ValueError):
    last = None
today = datetime.date.today()
done = last is not None and (last.year, last.month) == (today.year, today.month)
when = f"{last:%B} {last.day}, {last.year}" if last else None
if done:
    subject, text = "Your server backups are up to date", f"Both servers were last backed up to Google Drive on {when}."
else:
    subject = "This month's server backup hasn't finished"
    text = f"The last backup of both servers finished on {when}." if when else "No backup of both servers has finished yet."
    if today.day < 7:
        retry = "It tries at 5am on the 1st to the 7th, so it may still finish by itself."
    else:
        retry = "It has stopped trying for this month, so ask Claude Code on that Mac to run it."
    text += (f"\n\nYour Home Desk Mac makes these backups. {retry} Check that the Mac is on, online, and that Google Drive "
             "is running. The details are in ~/Library/Logs/server-backups.log on that Mac.\n\n"
             "Your older backups are still in Google Drive.")
print(subject + "\n\n" + text)
if not done or "--test" in sys.argv:
    send(subject, text)
    print("\nemailed")
