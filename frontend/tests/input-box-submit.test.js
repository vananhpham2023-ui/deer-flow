import assert from "node:assert/strict";
import process from "node:process";

process.env.SKIP_ENV_VALIDATION = "1";

const { canSubmitPromptInput } = await import("../src/core/threads/input-submit.ts");

assert.equal(
  canSubmitPromptInput({ text: "hello", files: [] }),
  true,
  "text-only messages should submit"
);

assert.equal(
  canSubmitPromptInput({ text: "   ", files: [{ filename: "notes.txt" }] }),
  true,
  "attachment-only messages should submit"
);

assert.equal(
  canSubmitPromptInput({ text: "   ", files: [] }),
  false,
  "empty messages should not submit"
);
