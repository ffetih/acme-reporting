package io.tech.siose.acme.reporting.metrics;

import java.math.BigDecimal;
import java.time.LocalDate;
import java.util.List;
import java.util.function.Supplier;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.stereotype.Repository;
import org.springframework.transaction.PlatformTransactionManager;
import org.springframework.transaction.support.TransactionTemplate;

/**
 * Reads one dealer's figures as the database user {@code metrics_api}.
 *
 * <p>Every read runs inside {@link #inScope}: one read-only transaction that first sets
 * {@code app.customer} and {@code app.dealer} transaction-locally. Row-Level Security
 * (db/init/06-metrics-api.sh) then shows only that dealer's rows. The {@code WHERE dealer_code}
 * in each query is for the query planner; the security does not depend on it.
 */
@Repository
class MetricsRepository {

    private final JdbcClient jdbc;
    private final TransactionTemplate readOnlyTx;

    MetricsRepository(JdbcClient jdbc, PlatformTransactionManager transactionManager) {
        this.jdbc = jdbc;
        this.readOnlyTx = new TransactionTemplate(transactionManager);
        this.readOnlyTx.setReadOnly(true);
    }

    <T> T inScope(Dealer dealer, Supplier<T> work) {
        return readOnlyTx.execute(status -> {
            jdbc.sql("SELECT set_config('app.customer', :customer, true), set_config('app.dealer', :dealer, true)")
                    .param("customer", dealer.customer())
                    .param("dealer", dealer.code())
                    .query()
                    .singleRow();
            return work.get();
        });
    }

    Summary summary(Dealer dealer, LocalDate from, LocalDate to) {
        return inScope(
                dealer,
                () -> jdbc.sql("""
                        SELECT count(*)                         AS deliveries,
                               coalesce(sum(amount_try), 0)     AS revenue,
                               coalesce(round(100.0 * count(*) FILTER (WHERE status <> 'DELIVERED')
                                              / nullif(count(*), 0), 2), 0) AS late_or_returned_pct
                        FROM delivery
                        WHERE dealer_code = :dealer AND delivered_on BETWEEN :from AND :to
                        """)
                        .param("dealer", dealer.code())
                        .param("from", from)
                        .param("to", to)
                        .query(Summary.class)
                        .single());
    }

    List<DailyRevenue> dailyRevenue(Dealer dealer, LocalDate from, LocalDate to) {
        return inScope(
                dealer,
                () -> jdbc.sql("""
                        SELECT delivered_on AS day, sum(amount_try) AS revenue
                        FROM delivery
                        WHERE dealer_code = :dealer AND delivered_on BETWEEN :from AND :to
                        GROUP BY delivered_on
                        ORDER BY delivered_on
                        """)
                        .param("dealer", dealer.code())
                        .param("from", from)
                        .param("to", to)
                        .query(DailyRevenue.class)
                        .list());
    }

    List<ProductRevenue> byProduct(Dealer dealer, LocalDate from, LocalDate to) {
        return inScope(
                dealer,
                () -> jdbc.sql("""
                        SELECT p.name AS product, sum(d.quantity) AS quantity, sum(d.amount_try) AS revenue
                        FROM delivery d
                        JOIN product p ON p.sku = d.sku
                        WHERE d.dealer_code = :dealer AND d.delivered_on BETWEEN :from AND :to
                        GROUP BY p.name
                        ORDER BY revenue DESC
                        """)
                        .param("dealer", dealer.code())
                        .param("from", from)
                        .param("to", to)
                        .query(ProductRevenue.class)
                        .list());
    }

    List<DeliveryRow> latestDeliveries(Dealer dealer, int limit) {
        return inScope(
                dealer,
                () -> jdbc.sql("""
                        SELECT d.delivered_on, p.name AS product, d.quantity, d.amount_try, d.status
                        FROM delivery d
                        JOIN product p ON p.sku = d.sku
                        WHERE d.dealer_code = :dealer
                        ORDER BY d.delivered_on DESC, d.id DESC
                        LIMIT :limit
                        """)
                        .param("dealer", dealer.code())
                        .param("limit", limit)
                        .query(DeliveryRow.class)
                        .list());
    }

    record Summary(long deliveries, BigDecimal revenue, BigDecimal lateOrReturnedPct) {}

    record DailyRevenue(LocalDate day, BigDecimal revenue) {}

    record ProductRevenue(String product, long quantity, BigDecimal revenue) {}

    record DeliveryRow(LocalDate deliveredOn, String product, int quantity, BigDecimal amountTry, String status) {}
}
