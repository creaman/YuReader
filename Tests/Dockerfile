FROM python:3.12-slim AS checks

FROM python:3.12-slim AS translation-test
RUN apt-get update && apt-get install -y --no-install-recommends libgl1 libglib2.0-0 libxext6 libsm6 libxrender1 && rm -rf /var/lib/apt/lists/*
RUN pip install --no-cache-dir uv==0.13.15
RUN uv pip install --system --no-cache pdf2zh-next==2.10.2 babeldoc==0.7.1 && pdf2zh --version
ENV HOME=/cache
