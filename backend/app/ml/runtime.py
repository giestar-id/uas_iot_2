from __future__ import annotations

import asyncio
from collections.abc import Callable
from concurrent.futures import ThreadPoolExecutor
from functools import partial
from typing import ParamSpec, TypeVar

P = ParamSpec("P")
T = TypeVar("T")

# Dedicated bounded thread pool for CPU-bound ML work (MTCNN, FaceNet, SVM)
# so heavy inference/training never blocks FastAPI's asyncio event loop.
_ml_executor = ThreadPoolExecutor(max_workers=2, thread_name_prefix="ml-worker")


async def run_ml_task(func: Callable[P, T], *args: P.args, **kwargs: P.kwargs) -> T:
    """Offload a synchronous CPU-bound ML function to the dedicated ML thread pool."""
    loop = asyncio.get_running_loop()
    call = partial(func, *args, **kwargs)
    return await loop.run_in_executor(_ml_executor, call)


def shutdown_ml_executor() -> None:
    _ml_executor.shutdown(wait=False, cancel_futures=True)
