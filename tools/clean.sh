#!/bin/zsh
# clean.sh <file>...: takes this Mac's name, folders and IDs out of a log, and messages of the screenshot tool and the test shell.
host=$(scutil --get LocalHostName); root=$(cd "$(dirname "$0")/../.." && pwd -P)
sed -i '' -E "/^Detected file type|^Note: No display|^Wrote screenshot|no matches found:/d; s|$host|living-room|gI; s|(/private)?${root#/private}|…|g; s|$HOME|~|g; s/[0-9A-F]{8}(-[0-9A-F]{4}){3}-[0-9A-F]{12}/…/g" "$@"
