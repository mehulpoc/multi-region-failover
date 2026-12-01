# syntax=docker/dockerfile:1.7
FROM --platform=linux/arm64 public.ecr.aws/docker/library/python:3.13-slim
RUN useradd --system --uid 1001 agentuser
WORKDIR /app
COPY agent.py /app/agent.py
USER agentuser
EXPOSE 8080
ENTRYPOINT ["python3", "/app/agent.py"]
