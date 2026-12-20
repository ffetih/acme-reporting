package io.tech.siose.acme.reporting.metrics;

import io.tech.siose.acme.reporting.metrics.MetricsRepository.DailyRevenue;
import io.tech.siose.acme.reporting.metrics.MetricsRepository.DeliveryRow;
import io.tech.siose.acme.reporting.metrics.MetricsRepository.ProductRevenue;
import io.tech.siose.acme.reporting.metrics.MetricsRepository.Summary;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDate;
import java.time.ZoneId;
import java.util.List;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.security.oauth2.jwt.Jwt;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

/**
 * The only way a dealer reaches data from Grafana. There is no "dealer" parameter anywhere: the
 * dealer is always the one in the access token. {@code from}/{@code to} are epoch milliseconds,
 * which is what Grafana's {@code ${__from}} and {@code ${__to}} produce.
 */
@RestController
@RequestMapping("/v1/me")
class MetricsController {

    private static final Duration DEFAULT_RANGE = Duration.ofDays(90);
    private static final long MAX_RANGE_DAYS = 400;
    private static final int MAX_LIMIT = 100;

    private final MetricsRepository repository;
    private final ZoneId zone;

    MetricsController(MetricsRepository repository, @Value("${metrics.zone}") ZoneId zone) {
        this.repository = repository;
        this.zone = zone;
    }

    @GetMapping
    Me me(@AuthenticationPrincipal Jwt jwt) {
        Dealer dealer = DealerResolver.fromToken(jwt);
        return new Me(dealer.code(), dealer.customer(), jwt.getClaimAsString("azp"));
    }

    @GetMapping("/summary")
    Summary summary(
            @AuthenticationPrincipal Jwt jwt,
            @RequestParam(required = false) Long from,
            @RequestParam(required = false) Long to) {
        Range range = range(from, to);
        return repository.summary(DealerResolver.fromToken(jwt), range.from(), range.to());
    }

    @GetMapping("/daily-revenue")
    List<DailyRevenue> dailyRevenue(
            @AuthenticationPrincipal Jwt jwt,
            @RequestParam(required = false) Long from,
            @RequestParam(required = false) Long to) {
        Range range = range(from, to);
        return repository.dailyRevenue(DealerResolver.fromToken(jwt), range.from(), range.to());
    }

    @GetMapping("/by-product")
    List<ProductRevenue> byProduct(
            @AuthenticationPrincipal Jwt jwt,
            @RequestParam(required = false) Long from,
            @RequestParam(required = false) Long to) {
        Range range = range(from, to);
        return repository.byProduct(DealerResolver.fromToken(jwt), range.from(), range.to());
    }

    @GetMapping("/deliveries")
    List<DeliveryRow> deliveries(
            @AuthenticationPrincipal Jwt jwt, @RequestParam(defaultValue = "20") int limit) {
        if (limit < 1 || limit > MAX_LIMIT) {
            throw new IllegalArgumentException("limit must be between 1 and " + MAX_LIMIT);
        }
        return repository.latestDeliveries(DealerResolver.fromToken(jwt), limit);
    }

    private Range range(Long fromMillis, Long toMillis) {
        Instant to = toMillis == null ? Instant.now() : Instant.ofEpochMilli(toMillis);
        Instant from = fromMillis == null ? to.minus(DEFAULT_RANGE) : Instant.ofEpochMilli(fromMillis);
        LocalDate fromDay = LocalDate.ofInstant(from, zone);
        LocalDate toDay = LocalDate.ofInstant(to, zone);
        if (fromDay.isAfter(toDay)) {
            throw new IllegalArgumentException("from must not be after to");
        }
        if (fromDay.plusDays(MAX_RANGE_DAYS).isBefore(toDay)) {
            throw new IllegalArgumentException("the range may not exceed " + MAX_RANGE_DAYS + " days");
        }
        return new Range(fromDay, toDay);
    }

    record Range(LocalDate from, LocalDate to) {}

    record Me(String dealer, String customer, String authorizedParty) {}
}
