**Pictures and files work inside the app now.**

- Pictures show in the description and the comments, where they are in Jira. Click one to see it large
- Every file is listed under the description. Right-click to open, save or copy it
- Small files load in advance, and big ones only when you ask
- Copies are deleted by themselves: a week after you last looked at them, big ones after a day, and those of a finished issue when you close it

**Fixed:** clicking a file opened an error page in the browser.

To update, open Settings in ZenJira and click **Update**. To install it for the first time, in Terminal:

    curl -fsSL https://raw.githubusercontent.com/idanso/ZenJira/master/get.sh | bash

Or download the `.dmg`, open it, and drag ZenJira to Applications. macOS blocks it the first time: try to open it once, then go to System Settings, Privacy & Security, and click Open Anyway.

Needs macOS 26 or later and Jira Cloud.
