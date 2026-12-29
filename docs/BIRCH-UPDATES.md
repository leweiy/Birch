# Local Birch updates

Build on the Mac with `./build.sh`, install that bundle in /Applications/Birch.app,
then run `/usr/bin/python3 -I scripts/setup-birch-updates.py` from the Birch checkout.
This registers the installed copy and loads the per-user LaunchAgent
`com.zach.birch.local-build`. Repeat setup after changing the helper itself.

Every 15 minutes while logged in, the agent checks the local birch branch. It only
builds a descendant of the registered commit that also matches the published
leweiy/Birch birch branch exactly. It never pulls or publishes changes. Approval
is the existing local commit and push workflow. A push from a different machine
also needs a local fast-forward. An isolated clone keeps local edits out of the build.

The helper verifies the app identity and code signature before publishing a
receipt in Library/Application Support/Birch Updates under the user's home
directory. Birch checks that folder at launch and every minute. Check for Updates
reads the local receipt immediately. Search's feed still supplies optional add-ons.

Restart to Update uses the ordinary quit path. Cancelling quit cancels installation.
After exit the helper verifies both code hashes, exchanges the bundles atomically,
and opens Birch. If the open command fails, the helper swaps back and reopens the
previous build. A crash after a successful open is outside that check. Previous.app
retains the last working copy. See build.log and last-error.log in the same folder.

Run `/usr/bin/python3 -I Tests/birch_update.py` for the disposable macOS bundle test
and `swift test --filter 'BirchUpdateTests|UpdateNoticeTests|RelaunchTests'` for
receipt and UI checks.
