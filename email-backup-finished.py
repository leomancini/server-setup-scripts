#!/usr/bin/env python3
"""Emails that a server's monthly backup finished.

  email-backup-finished.py <server> <YYYY-MM-DD> <bytes> <backups kept> [--dry-run]

Run by server-backup-export when the Mac reports a finished backup. Who gets it
is in ~/.config/server-backup-emails.env (not in git), one line per server:
fcc=address,address. FROM and MAIL_ENV come from ~/.config/check-claude-models.env.
"""
import base64, datetime, os, sys, urllib.parse, urllib.request

SERVERS = {
    "fcc": ("The FCC server backup finished", "the FCC server", "the shared FCC folder in Google Drive, under Server Backups",
            "\n- Not included: the pixel map tiles, which are saved separately because they don't change",
            "https://drive.google.com/drive/folders/1KesIkgQhBuCrbmXo7NNfxflphimhiDmQ",
            "The backup contains the server's passwords and API keys, so please don't share it outside FCC.\n\n"),
    "leo": ("Your personal server backup finished", "your personal server", "your Google Drive, under Code / Backups / Dreamhost", "", "", ""),
}


def read_env(path):
    values = {}
    for line in open(os.path.expanduser(path)):
        name, eq, value = line.strip().partition("=")
        if eq and not name.startswith("#"):
            values[name.strip()] = value.strip().strip("\"'")
    return values


server, date, size, kept = sys.argv[1:5]
date, size, kept = datetime.date.fromisoformat(date), int(size), int(kept)
subject, name, place, left_out, link, note = SERVERS[server]
to = read_env("~/.config/server-backup-emails.env")[server]
following = (date.replace(day=1) + datetime.timedelta(days=32)).replace(day=1)
amount = f"{size / 1e9:.1f} GB" if size >= 1e9 else f"{size / 1e6:.0f} MB"
text = f"""The {date:%B} backup of {name} finished on {date:%B} {date.day}, {date.year}. It's saved in {place}, and every file was checked.{chr(10) + link if link else ""}

- Size: {amount}
- Included: the apps, websites, databases and server settings{left_out}
- Backups saved: {kept} (the newest three are kept)

{note}The next backup is due on {following:%B} {following.day}. This email is sent automatically each time one finishes."""
print(subject + "\n\n" + text)
if "--dry-run" not in sys.argv:
    settings = read_env("~/.config/check-claude-models.env")
    mail = read_env(settings["MAIL_ENV"])
    fields = {"from": settings["FROM"], "to": to, "subject": subject, "text": text}
    request = urllib.request.Request(
        f"https://api.mailgun.net/v3/{mail['MAILGUN_DOMAIN']}/messages",
        data=urllib.parse.urlencode(fields).encode(),
        headers={"Authorization": "Basic " + base64.b64encode(f"api:{mail['MAILGUN_API_KEY']}".encode()).decode()},
    )
    urllib.request.urlopen(request, timeout=30).read()
    print("\nemailed")
