import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";

const repoRoot = process.cwd();

const startBat = fs.readFileSync(path.join(repoRoot, "start-windows.bat"), "utf8");
const backupBat = fs.readFileSync(path.join(repoRoot, "backup-custom.bat"), "utf8");

assert.match(startBat, /set\s+"EXPECTED_BRANCH=custom"/i, "start-windows.bat should require custom branch");
assert.match(startBat, /backup-custom\.bat/i, "start-windows.bat should call backup-custom.bat before startup");
assert.match(startBat, /git fetch origin main/i, "start-windows.bat should fetch official main while staying on custom");
assert.match(startBat, /git merge origin\/main/i, "start-windows.bat should merge origin/main into custom");
assert.doesNotMatch(startBat, /git switch main/i, "start-windows.bat should not switch the working tree to main");
assert.doesNotMatch(startBat, /git switch custom/i, "start-windows.bat should not need to switch back to custom");
assert.doesNotMatch(startBat, /echo \[INFO\]\s+1\) git status/i, "start-windows.bat should not contain unescaped ) list items inside batch blocks");
assert.match(startBat, /echo \[INFO\]\s+1\^\) git status/i, "start-windows.bat should escape ) list items inside batch blocks");
assert.match(startBat, /scripts\\start-windows\.ps1/i, "start-windows.bat should still invoke the PowerShell startup script");
assert.match(startBat, /merge.*conflict|conflict.*merge/i, "start-windows.bat should mention merge conflict handling");
assert.match(startBat, /pause/i, "start-windows.bat should use a durable pause on failure");
assert.doesNotMatch(startBat, /set\s*\/p\s+_DEERFLOW_PAUSE/i, "start-windows.bat should not rely on set /p for failure pause");
assert.match(startBat, /git fetch origin main[\s\S]*git merge origin\/main[\s\S]*scripts\\start-windows\.ps1/i, "start-windows.bat should merge fetched official main and still launch when already up to date");

assert.match(backupBat, /set\s+"EXPECTED_BRANCH=custom"/i, "backup-custom.bat should stay scoped to custom branch");
assert.doesNotMatch(backupBat, /git switch main/i, "backup-custom.bat should not switch branches");
assert.doesNotMatch(backupBat, /git merge main/i, "backup-custom.bat should not merge official main");
assert.match(backupBat, /set\s*\/p\s+"COMMIT_MESSAGE=Enter a commit message for this backup/i, "backup-custom.bat should prompt for a commit message when none is provided");
assert.doesNotMatch(backupBat, /backend\/.langgraph_api/i, "backup-custom.bat should not try to exclude already gitignored backend/.langgraph_api");

const startPs1 = fs.readFileSync(path.join(repoRoot, "scripts", "start-windows.ps1"), "utf8");
assert.match(startPs1, /\$ports = @\(2024, 8001, 2026\)/, "start-windows.ps1 should preflight 2026 instead of 3000");
assert.match(startPs1, /pnpm run dev -- --port 2026/i, "start-windows.ps1 should start Next dev on port 2026");
assert.match(startPs1, /Wait-PortTcp -Port 2026/i, "start-windows.ps1 should wait for frontend port 2026");
assert.match(startPs1, /Opening browser: http:\/\/localhost:2026/i, "start-windows.ps1 should open the browser on 2026");

console.log("OK");
