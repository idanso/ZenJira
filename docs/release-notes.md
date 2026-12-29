**Changing a status asks only for what is missing.**

- **Fixed:** when a step needs a field that the issue already has, like Support Area, ZenJira no longer asks for it again
- If the issue already has everything, it moves right away
- If something is missing, like Resolution, that comes first. The fields that are already filled in show their value, and you can still change them there

To update, open Settings in ZenJira and click **Update**. To install it for the first time, in Terminal:

    curl -fsSL https://raw.githubusercontent.com/idanso/ZenJira/master/get.sh | bash

Or download the `.dmg`, open it, and drag ZenJira to Applications. macOS blocks it the first time: try to open it once, then go to System Settings, Privacy & Security, and click Open Anyway.

Needs macOS 26 or later and Jira Cloud.
