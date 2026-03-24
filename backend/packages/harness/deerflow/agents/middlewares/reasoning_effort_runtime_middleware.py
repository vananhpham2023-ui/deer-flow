"""Strip duplicate runtime reasoning settings before model binding."""

from __future__ import annotations

from collections.abc import Awaitable, Callable
from typing import override

from langchain.agents import AgentState
from langchain.agents.middleware import AgentMiddleware
from langchain.agents.middleware.types import ModelCallResult, ModelRequest, ModelResponse


class ReasoningEffortRuntimeMiddleware(AgentMiddleware[AgentState]):
    """Remove runtime reasoning_effort when the model instance already owns it.

    LangChain passes request.model_settings back into model.bind()/bind_tools().
    For ChatOpenAI, reasoning_effort is typically already set on the model
    instance itself, so forwarding it again as a bind-time kwarg causes a
    duplicate keyword argument error.
    """

    def _strip_duplicate_reasoning_effort(self, request: ModelRequest) -> ModelRequest:
        model_settings = dict(request.model_settings)
        if "reasoning_effort" not in model_settings:
            return request

        if getattr(request.model, "reasoning_effort", None) is None:
            return request

        model_settings.pop("reasoning_effort", None)
        return request.override(model_settings=model_settings)

    @override
    def wrap_model_call(
        self,
        request: ModelRequest,
        handler: Callable[[ModelRequest], ModelResponse],
    ) -> ModelCallResult:
        return handler(self._strip_duplicate_reasoning_effort(request))

    @override
    async def awrap_model_call(
        self,
        request: ModelRequest,
        handler: Callable[[ModelRequest], Awaitable[ModelResponse]],
    ) -> ModelCallResult:
        return await handler(self._strip_duplicate_reasoning_effort(request))
