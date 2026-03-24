from __future__ import annotations

from collections.abc import Callable

from langchain.agents import AgentState
from langchain.agents.middleware.types import ModelRequest, ModelResponse
from langchain_core.language_models.chat_models import BaseChatModel
from langchain_core.messages import AIMessage, HumanMessage

from deerflow.agents.middlewares.reasoning_effort_runtime_middleware import (
    ReasoningEffortRuntimeMiddleware,
)


class _FakeModel(BaseChatModel):
    reasoning_effort: str | None = "high"

    @property
    def _llm_type(self) -> str:
        return "fake"

    def _generate(self, *args, **kwargs):  # type: ignore[override]
        raise NotImplementedError

    def _stream(self, *args, **kwargs):  # type: ignore[override]
        raise NotImplementedError


def test_reasoning_effort_removed_from_runtime_model_settings_when_model_already_has_it():
    middleware = ReasoningEffortRuntimeMiddleware()

    request = ModelRequest(
        model=_FakeModel(),
        messages=[HumanMessage(content="hello")],
        tools=[],
        system_message=None,
        response_format=None,
        state=AgentState(messages=[]),
        runtime=None,
        model_settings={"reasoning_effort": "high"},
    )

    captured: dict = {}

    def handler(next_request: ModelRequest) -> ModelResponse:
        captured.update(next_request.model_settings)
        return ModelResponse(result=[AIMessage(content="ok")])

    middleware.wrap_model_call(request, handler)

    assert "reasoning_effort" not in captured
