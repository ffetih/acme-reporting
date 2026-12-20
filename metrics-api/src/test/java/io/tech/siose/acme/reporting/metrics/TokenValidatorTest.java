package io.tech.siose.acme.reporting.metrics;

import static org.assertj.core.api.Assertions.assertThat;

import java.time.Instant;
import java.util.Set;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.springframework.security.oauth2.core.OAuth2TokenValidator;
import org.springframework.security.oauth2.jwt.Jwt;

@DisplayName("Tokens must come from tenant acme and be issued to Grafana's client (ADR-0011)")
class TokenValidatorTest {

    private static final String ACME = "http://id.localtest.me:8080/realms/acme";
    private final OAuth2TokenValidator<Jwt> validator =
            SecurityConfiguration.jwtValidator(ACME, Set.of("acme-reporting"));

    @Test
    @DisplayName("Accepts an acme token issued to acme-reporting")
    void acceptsGrafanaToken() {
        assertThat(validator.validate(jwt(ACME, "acme-reporting")).hasErrors()).isFalse();
    }

    @Test
    @DisplayName("Rejects an acme token issued to another client, e.g. acme-portal")
    void rejectsOtherClient() {
        assertThat(validator.validate(jwt(ACME, "acme-portal")).hasErrors()).isTrue();
    }

    @Test
    @DisplayName("Rejects a token from another tenant's issuer")
    void rejectsOtherIssuer() {
        assertThat(validator
                        .validate(jwt("http://id.localtest.me:8080/realms/beta", "acme-reporting"))
                        .hasErrors())
                .isTrue();
    }

    private static Jwt jwt(String issuer, String azp) {
        return Jwt.withTokenValue("t")
                .header("alg", "RS256")
                .issuer(issuer)
                .subject("user-1")
                .claim("azp", azp)
                .issuedAt(Instant.now())
                .expiresAt(Instant.now().plusSeconds(300))
                .build();
    }
}
