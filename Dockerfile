FROM nousresearch/hermes-agent:latest
USER root
RUN uv pip install ddgs --python /opt/hermes/.venv/bin/python3 --no-cache
RUN apt-get update && apt-get install -y chromium chromium-driver && \
    ln -s /usr/bin/chromium /usr/bin/chrome && \
    ln -s /usr/bin/chromium /usr/bin/google-chrome
