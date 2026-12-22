"""Checks App/AppStore/listing.md against App Store Connect's limits."""
import re
import sys
from pathlib import Path

LIMITS = {"Name": 30, "Subtitle": 30, "Promotional text": 170, "Keywords": 100, "Description": 4000}
text = (Path(__file__).resolve().parent.parent / "App/AppStore/listing.md").read_text()
parts = re.split(r"^## (\S+)\s*$", text, flags=re.M)
problems = []
for code, body in zip(parts[1::2], parts[2::2], strict=True):
    fields = {name: (re.search(rf"\*\*{name}:\*\*[ ]*(.*)", body) or [None, ""])[1].strip() for name in LIMITS}
    fields["Description"] = body.split("**Description:**", 1)[-1].strip()
    for name, limit in LIMITS.items():
        if not 0 < len(fields[name]) <= limit:
            problems.append(f"{code}: {name} is {len(fields[name])} characters, the limit is {limit}")
    title = set(re.findall(r"\w+", f"{fields['Name']} {fields['Subtitle']}".lower()))
    if repeated := [word for word in fields["Keywords"].split(",") if word.lower() in title]:
        problems.append(f"{code}: keywords repeat the name or subtitle: {', '.join(repeated)}")
print("\n".join(problems) or "The listing fits.")
sys.exit(bool(problems))
