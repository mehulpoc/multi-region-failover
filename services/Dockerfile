# syntax=docker/dockerfile:1.7
# Multi-stage ARM64 Dockerfile building one Spring Boot 3.5 service image per --build-arg SERVICE=<svc>
FROM --platform=linux/arm64 eclipse-temurin:21-jdk-jammy AS builder
ARG SERVICE
WORKDIR /workspace

COPY pom.xml ./
COPY common/pom.xml common/pom.xml
COPY common-db/pom.xml common-db/pom.xml
COPY svc-availability/pom.xml svc-availability/pom.xml
COPY svc-quote/pom.xml svc-quote/pom.xml
COPY svc-tax/pom.xml svc-tax/pom.xml
COPY svc-booking/pom.xml svc-booking/pom.xml
COPY svc-worker/pom.xml svc-worker/pom.xml
COPY svc-api/pom.xml svc-api/pom.xml

RUN apt-get update && apt-get install -y --no-install-recommends maven && rm -rf /var/lib/apt/lists/*
COPY . .
RUN test -n "${SERVICE}" && mvn -B -pl "${SERVICE}" -am package -DskipTests \
    && cp "${SERVICE}/target/${SERVICE}-"*.jar /workspace/app.jar

FROM --platform=linux/arm64 eclipse-temurin:21-jre-jammy
RUN useradd --system --uid 1001 appuser
WORKDIR /app
COPY --from=builder /workspace/app.jar /app/app.jar
USER appuser

EXPOSE 8080
HEALTHCHECK --interval=15s --timeout=3s --start-period=20s --retries=3 \
  CMD curl -fsS http://127.0.0.1:8080/health/ingress || exit 1

ENTRYPOINT ["java", "-XX:MaxRAMPercentage=75.0", "-jar", "/app/app.jar"]
