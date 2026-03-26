import type { PromptInputMessage } from "@/components/ai-elements/prompt-input";

export function canSubmitPromptInput(message: PromptInputMessage) {
  const hasText = message.text.trim().length > 0;
  const hasFiles = Array.isArray(message.files) && message.files.length > 0;
  return hasText || hasFiles;
}
