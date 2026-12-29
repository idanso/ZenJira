**Messages to a sleeping session work again.**

- **Fixed:** sending a message to an agent could fail with "is a terminal agent. This Orca host can't send to terminal agents by ID yet". It happened when the agent's terminal wasn't running in Orca, for example after Orca restarted
- ZenJira now opens the session in Orca, waits for the agent to be ready, and then sends your message
- If the agent takes too long, your message stays in the box
- **Open in Orca** finds the right terminal in more cases

To update, open Settings in ZenJira and click **Update**. To install it for the first time, in Terminal:

    curl -fsSL https://raw.githubusercontent.com/idanso/ZenJira/master/get.sh | bash

Or download the `.dmg`, open it, and drag ZenJira to Applications. macOS blocks it the first time: try to open it once, then go to System Settings, Privacy & Security, and click Open Anyway.

Needs macOS 26 or later and Jira Cloud.
