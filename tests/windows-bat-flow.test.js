import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";

const repoRoot = process.cwd();

const startBat = fs.readFileSync(path.join(repoRoot, "start-windows.bat"), "utf8");
const backupBat = fs.readFileSync(path.join(repoRoot, "backup-custom.bat"), "utf8");

assert.match(startBat, /set\s+"EXPECTED_BRANCH=custom"/i, "start-windows.bat should require custom branch");
assert.match(startBat, /backup-custom\.bat/i, "start-windows.bat should call backup-custom.bat before startup");
assert.match(startBat, /git switch main/i, "start-windows.bat should switch to main before pulling upstream");
assert.match(startBat, /git pull --ff-only origin main/i, "start-windows.bat should fast-forward pull official main");
assert.match(startBat, /git switch custom/i, "start-windows.bat should switch back to custom after updating main");
assert.match(startBat, /git merge main/i, "start-windows.bat should merge main into custom");
assert.match(startBat, /scripts\\start-windows\.ps1/i, "start-windows.bat should still invoke the PowerShell startup script");
assert.match(startBat, /merge.*conflict|conflict.*merge/i, "start-windows.bat should mention merge conflict handling");
assert.match(startBat, /Press Enter to close this window/i, "start-windows.bat should pause on failure");

assert.match(backupBat, /set\s+"EXPECTED_BRANCH=custom"/i, "backup-custom.bat should stay scoped to custom branch");
assert.doesNotMatch(backupBat, /git switch main/i, "backup-custom.bat should not switch branches");
assert.doesNotMatch(backupBat, /git merge main/i, "backup-custom.bat should not merge official main");
assert.match(backupBat, /set\s*\/p\s+"COMMIT_MESSAGE=Enter a commit message for this backup/i, "backup-custom.bat should prompt for a commit message when none is provided");

console.log("OK");
