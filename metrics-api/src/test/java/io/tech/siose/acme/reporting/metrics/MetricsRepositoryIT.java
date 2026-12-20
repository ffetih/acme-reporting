package io.tech.siose.acme.reporting.metrics;

import static org.assertj.core.api.Assertions.assertThat;

import io.tech.siose.acme.reporting.metrics.MetricsRepository.Summary;
import java.nio.file.Path;
import java.time.LocalDate;
import javax.sql.DataSource;
import org.junit.jupiter.api.BeforeAll;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.jdbc.datasource.DataSourceTransactionManager;
import org.springframework.jdbc.datasource.DriverManagerDataSource;
import org.testcontainers.junit.jupiter.Container;
import org.testcontainers.junit.jupiter.Testcontainers;
import org.testcontainers.postgresql.PostgreSQLContainer;
import org.testcontainers.utility.MountableFile;

/**
 * Runs the real init scripts (../db/init) in Postgres 18 and checks the dealer wall with the real
 * database user metrics_api: Row-Level Security alone must limit every query to the dealer in scope.
 */
@Testcontainers
@DisplayName("metrics_api sees exactly one dealer, and only inside a scope")
class MetricsRepositoryIT {

    private static final String API_PASSWORD = "it-metrics-api";

    @Container
    static final PostgreSQLContainer POSTGRES = new PostgreSQLContainer("postgres:18")
            .withDatabaseName("reporting")
            .withUsername("postgres")
            .withPassword("postgres")
            .withEnv("GRAFANA_READER_PASSWORD", "it-reader")
            .withEnv("METRICS_API_DB_PASSWORD", API_PASSWORD)
            .withCopyFileToContainer(
                    MountableFile.forHostPath(Path.of("..", "db", "init")), "/docker-entrypoint-initdb.d/");

    private static final Dealer ISTANBUL = new Dealer("DNN-34-0012", "DNN");
    private static final Dealer ANKARA = new Dealer("DNN-06-0003", "DNN");

    private static JdbcClient api;
    private static JdbcClient admin;
    private static MetricsRepository repository;

    @BeforeAll
    static void connect() {
        DataSource apiDataSource = new DriverManagerDataSource(POSTGRES.getJdbcUrl(), "metrics_api", API_PASSWORD);
        api = JdbcClient.create(apiDataSource);
        admin = JdbcClient.create(new DriverManagerDataSource(POSTGRES.getJdbcUrl(), "postgres", "postgres"));
        repository = new MetricsRepository(api, new DataSourceTransactionManager(apiDataSource));
    }

    @Test
    @DisplayName("The summary equals what an admin counts for that dealer")
    void summaryMatchesAdminCount() {
        LocalDate from = LocalDate.now().minusDays(400);
        LocalDate to = LocalDate.now();
        long expected = admin.sql("SELECT count(*) FROM delivery WHERE dealer_code = 'DNN-34-0012'")
                .query(Long.class)
                .single();

        Summary summary = repository.summary(ISTANBUL, from, to);

        assertThat(summary.deliveries()).isEqualTo(expected).isPositive();
    }

    @Test
    @DisplayName("In scope, a query with no WHERE at all still sees one dealer")
    void rlsAloneLimitsToTheDealer() {
        Long dealers = repository.inScope(
                ISTANBUL,
                () -> api.sql("SELECT count(DISTINCT dealer_code) FROM delivery")
                        .query(Long.class)
                        .single());
        assertThat(dealers).isEqualTo(1L);
    }

    @Test
    @DisplayName("In DNN-34-0012's scope, DNN-06-0003's rows do not exist")
    void otherDealerOfSameCustomerIsInvisible() {
        Long rows = repository.inScope(
                ISTANBUL,
                () -> api.sql("SELECT count(*) FROM delivery WHERE dealer_code = :other")
                        .param("other", ANKARA.code())
                        .query(Long.class)
                        .single());
        assertThat(rows).isZero();
    }

    @Test
    @DisplayName("Outside a scope, and after one ends, metrics_api sees nothing")
    void failsClosedOutsideScope() {
        repository.inScope(
                ISTANBUL, () -> api.sql("SELECT 1").query(Integer.class).single());

        Long rows = api.sql("SELECT count(*) FROM delivery").query(Long.class).single();

        assertThat(rows).isZero();
    }

    @Test
    @DisplayName("A dealer under the wrong customer matches nothing")
    void mismatchedCustomerMatchesNothing() {
        Long rows = repository.inScope(
                new Dealer("DNN-34-0012", "NST"),
                () -> api.sql("SELECT count(*) FROM delivery").query(Long.class).single());
        assertThat(rows).isZero();
    }
}
