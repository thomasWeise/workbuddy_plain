"""
We want to patch out WorkBuddy's CLI sandbox.

Otherwise a 4GB address space limit will prevent some tools from working.
"""
import re
from pathlib import Path


print("Welcome to the WorkBuddy sandbox.cli Patching Script.")

ASAR = Path("/opt/WorkBuddy/resources/app.asar")
if not ASAR.exists():
    print(f"{ASAR!r} does not exist. We can quit here.")
    exit(0)

print(f"Analyzing file {ASAR!r}.")

# WorkBuddy forces `env[WORKBUDDY_ENABLE_LINUX_SANDBOX_CLI] = "1"` on Linux.
# Match both bare and quoted key forms, and both quote styles for the value.
PATTERN = (rb'((?:process\.)?env\s*\[\s*[^]\n]*WORKBUDDY_ENABLE_'
           rb'LINUX_SANDBOX_CLI[^]\n]*\]\s*=\s*)(["\'])1\2')

data = ASAR.read_bytes()
patched, count = re.subn(
    PATTERN, lambda m: m.group(1) + m.group(2) + b"0" + m.group(2), data)
if count == 0:
    print("No patchable content found. We can quit here.")
    exit(0)

ASAR.write_bytes(patched)
print(f'Patched {count} forced sandbox assignment(s) to "0".')
