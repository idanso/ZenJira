**Read what your agent says without squinting.**

- The conversation now fills the side of the issue. Drag the line to make it wider, and ZenJira remembers the width
- **Full screen** shows it in the whole window: ⇧⌘F, and Esc to go back
- Tables, lists, bold text and code look the way they should
- Scroll up to read earlier messages, not only the last answer
- **Copy** an answer, or **Use as a comment** to put it in the comment box and change it before you send it
- A bigger box to answer in. Return sends, and Shift-Return starts a new line

**Fixed:** Return starts a new line when you write a comment. ⌘Return sends it. Comments with bold code no longer fail in Jira, and tables arrive as real tables.

To update, open Settings in ZenJira and click **Update**. To install it for the first time, in Terminal:

    curl -fsSL https://raw.githubusercontent.com/idanso/ZenJira/master/get.sh | bash

Or download the `.dmg`, open it, and drag ZenJira to Applications. macOS blocks it the first time: try to open it once, then go to System Settings, Privacy & Security, and click Open Anyway.

Needs macOS 26 or later and Jira Cloud.
