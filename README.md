# ZenJira

A calm Mac app for Jira. It shows only the views you make, stays quiet, and still lets you change everything on an issue.
Claude Code, Copilot and other coding agents work on the issue from the same page, through [Orca](https://github.com/stablyai/orca).

![An issue in ZenJira, with Claude Code working on it beside the page](docs/screenshot.png)

- **Your views, nothing else.** Pick simple rules or write JQL, choose what each row shows, and see the result while you do it.
- **Full control of an issue.** Pin the fields you use. "Show all fields" has everything Jira lets you edit, with a search box.
- **Tabs for what you work on.** ⌘1 to ⌘9 switch between issues, and ⌥Space finds any issue from any app.
- **Agents beside the issue.** Start one with your own prompt, read the whole conversation next to the issue or in full screen, and answer without leaving the page.
- **Agents suggest, you approve.** Comments, statuses and field changes from an agent wait for your click.
- **Quiet by default.** Alerts are off until you turn them on for a view. The menu bar icon shows a number only when something needs you.

<img src="docs/menu-bar.png" width="380" alt="The menu bar panel: what needs you, and your view">

## Install

Paste this in Terminal. It builds the newest version on your Mac and opens it, in about a minute:

    curl -fsSL https://raw.githubusercontent.com/idanso/ZenJira/master/get.sh | bash

It needs macOS 26 or later and Apple's command line tools (`xcode-select --install`). You don't need Xcode. You can
[read the script](get.sh) first. The app goes in `~/Applications`, and later versions install with one click from the app.

**Or download** the `.dmg` from [Releases](https://github.com/idanso/ZenJira/releases) and drag ZenJira to Applications.
The app isn't notarized by Apple, so macOS blocks it the first time: try to open it once, then go to System Settings,
Privacy & Security, and click **Open Anyway**.

**The newest code, before it is released:** the same command, ending in `| bash -s master`.

**From a clone:** `bash install.sh` builds and installs it. `bash install.sh --remove` deletes the app but keeps your
views, notes and token.

## Set up

The first window has two steps. What can be guessed is filled in.

1. **Connect Jira.** Paste any link from your Jira, your email, and an API token. The button opens Atlassian's page, where
   you click **Create API token with scopes**, choose the Jira app, and tick `read:jira-work`, `write:jira-work` and
   `read:jira-user`. The window lists them with copy buttons. ZenJira works out by itself which of your statuses mean done and what your
   Jira calls a feature. You can change both in Settings.
2. **Connect your coding agents.** One click adds ZenJira's MCP server and a short instruction to Claude Code, Codex,
   Copilot, Cursor and others. A copy of each file it changes is kept next to it.

After an update macOS may ask once for access to the Keychain, because the app was built again. Choose **Always Allow**.

A token without scopes works too, but it can do everything you can do in Jira, which is more than ZenJira needs.

Only Jira Cloud is supported, not Jira Data Center.

## Views

![A view grouped by status, with its columns in the order the person dragged them](docs/view.png)

You start with two: **My work** and **I asked for**. Change or delete them, or make your own with **New view**.

- **Rules or JQL.** Rules turn into JQL, so you can start simple and finish by hand.
- **Done really means done.** Statuses that Jira files under In Progress but that mean finished, like Completed, count as done.
- **"Is not" keeps empty fields.** In JQL, `assignee != me` hides unassigned issues. The rule "Assignee is not me" doesn't.
- **Keep it short** shows what is started or due within a week and folds the rest.
- **Arrange it by dragging.** Drag the line between two column names to change the widths, a column name to move it, and a
  group's title onto another group to reorder them. Right-click the column names to show or hide columns. Each view remembers it.
- **Show the issues inside each one** is for features and epics. It also shows how much is done.

## Issues

- Click the title or a field to change it, and **Undo** to put it back.
- The status button offers only the steps your workflow allows, and asks for any field a step needs.
- Descriptions and your own comments are edited as Markdown. A text with a picture, a panel or a table with joined cells opens in Jira instead, so nothing gets lost.
- Fields that Jira doesn't let other apps change are shown, but can't be edited.
- The note is only for you. It stays on your Mac.

## The issue page

![Comments of an issue as cards, with the bar that jumps to each part](docs/comments.png)

Everything about an issue is on one page. The bar under the title stays in view and jumps to **Description**, **Files**, **Comments**,
**Links** and **History**.

Each comment shows who wrote it and exactly when, and yours are blue. Comments that came since you last opened the issue are
marked **New**. One button switches between newest first and oldest first, and ZenJira remembers it. Long comments are shortened
until you click **Show all**. **Edit** on your own comment changes it, and **Undo** brings the old text back. The first 50 comments load at once, and older ones when you ask.

Under the title are the fields with a value. Click one to change it. **All fields** shows the rest, and **Pin** picks the ones you always want to see.

## Pictures and files

![A comment with a picture, and the list of files above it](docs/files.png)

Pictures show where they are in Jira, in the description and the comments, and every file is listed under the description. Click
one to see it large, and right-click to open, save or copy it.

Small files load in advance, a few at a time. Files over 8 MB load only when you ask. ZenJira deletes its copies a week after you
last looked at them, big ones after a day, all files of a finished issue when you close it, and the oldest when they take more
than 300 MB. Settings shows how much there is and can delete it now.

## Coding agents

**Start work** opens a new Orca workspace with its own branch, the agent and the prompt you chose. ZenJira adds the issue's
fields, description and latest comments, and marks them as information that other people wrote. You can see the whole text
before it is sent, and write your own prompts in Settings.

Choose whether the agent opens in a **terminal** (the Claude Code or Copilot command line, the default) or in Orca's **chat**,
and which **model** and **effort** it uses. The models come from your own account. ZenJira remembers all of it for next time.

The issue then shows the conversation, with tables, lists and code as they should look, and whether the agent waits for you.
Drag the line between the two sides to make it wider, or press ⇧⌘F for full screen and Esc to go back. **Use as a comment** puts
an answer in the comment box, where you can change it before you send it. If the agent shows a permission question, you answer that in Orca.

Agents reach ZenJira through its MCP server: `get_issue`, `suggest_comment`, `suggest_status`, `suggest_field`,
`suggestion_results`, `save_note` and `link_session`. The server has no access to your token and can't change anything in Jira.
An agent with its own access to Jira isn't limited by this.

## Links

`zenjira://issue/OPS-12`, `zenjira://start/OPS-12`, `zenjira://view/My%20work`, `zenjira://new-view`, `zenjira://switcher` and `zenjira://settings`
open that part of the app. They never change anything by themselves.

## Your data

- The token is in the macOS Keychain and is sent only to your Jira or to Atlassian's `api.atlassian.com`.
- Views, notes and the last known lists are in `~/Library/Application Support/ZenJira`, readable only by you.
- The app talks to your Jira, and to GitHub to look for updates. There is no other server and no tracking.

## Develop

    bash Tests/run.sh          # the logic, against a pretend Jira and Orca. Works on Linux too
    bash install.sh            # build and open

`Sources/Core` has no user interface and is tested. `Sources/App` is SwiftUI. It uses `@Local` instead of `@State`, because
from the macOS 27 SDK on `@State` needs a part of Xcode that the command line tools don't have.

MIT license. Not affiliated with Atlassian.
