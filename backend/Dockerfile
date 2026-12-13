# syntax=docker/dockerfile:1.7
# The Sinew backend as a container image. Build from the repository root, because the build
# also reads contract/openapi.yaml and SinewKit's shared JSON:
#
#   docker build -f backend/Dockerfile -t sinew-api:dev .
#
# deploy/k8s/sinew-k8s.sh builds it for you and tags it with the commit.

# --- Build: generate the API from the contract, compile, test-free package -------------------
FROM eclipse-temurin:25-jdk AS build
# The Maven wrapper downloads Maven as a zip.
RUN apt-get update && apt-get install -y --no-install-recommends unzip && rm -rf /var/lib/apt/lists/*
WORKDIR /src
COPY contract/openapi.yaml contract/openapi.yaml
COPY Packages/SinewKit/Sources/SinewKit/Resources/equipment.json Packages/SinewKit/Sources/SinewKit/Resources/red-flags.json \
     Packages/SinewKit/Sources/SinewKit/Resources/
COPY backend/mvnw backend/pom.xml backend/
COPY backend/.mvn backend/.mvn
WORKDIR /src/backend
# Dependencies first, so editing code doesn't download them again.
RUN --mount=type=cache,target=/root/.m2 ./mvnw -B -q dependency:go-offline
COPY backend/src src
# Tests run in CI (./mvnw verify); the image build only packages.
RUN --mount=type=cache,target=/root/.m2 ./mvnw -B -q -DskipTests package \
    && cp target/sinew-api-*.jar /tmp/sinew-api.jar
# Unpack into layers (dependencies change rarely, the app often) for smaller updates.
RUN java -Djarmode=tools -jar /tmp/sinew-api.jar extract --layers --launcher --destination /tmp/app

# --- Run: a JRE, no build tools, not root -------------------------------------------------------
FROM eclipse-temurin:25-jre
RUN groupadd --system --gid 10001 sinew && useradd --system --uid 10001 --gid sinew --no-create-home sinew
WORKDIR /app
COPY --from=build /tmp/app/dependencies/ ./
COPY --from=build /tmp/app/spring-boot-loader/ ./
COPY --from=build /tmp/app/snapshot-dependencies/ ./
COPY --from=build /tmp/app/application/ ./
USER 10001:10001
# Inside a container the server must listen on every interface; the cluster decides who reaches it.
ENV HOST=0.0.0.0 \
    PORT=8787 \
    JAVA_TOOL_OPTIONS="-XX:MaxRAMPercentage=75 -XX:+ExitOnOutOfMemoryError"
EXPOSE 8787
ENTRYPOINT ["java", "org.springframework.boot.loader.launch.JarLauncher"]
