# Build with Maven on JDK 25, run on a JRE as a non-root user.
FROM maven:3-eclipse-temurin-25 AS build
WORKDIR /src
COPY pom.xml .
RUN mvn -B -ntp -q dependency:go-offline
COPY src src
# Tests run in CI and with ./mvnw verify (they need Docker for Testcontainers).
RUN mvn -B -ntp -DskipTests -Dspotless.check.skip=true package

FROM eclipse-temurin:25-jre
RUN useradd --system --uid 10001 app
COPY --from=build /src/target/metrics-api-*.jar /app/metrics-api.jar
USER 10001
EXPOSE 8084
ENTRYPOINT ["java", "-jar", "/app/metrics-api.jar"]
