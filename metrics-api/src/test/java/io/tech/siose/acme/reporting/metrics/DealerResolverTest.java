package io.tech.siose.acme.reporting.metrics;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

import io.tech.siose.acme.reporting.metrics.DealerResolver.NotADealerException;
import java.time.Instant;
import java.util.List;
import java.util.Map;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.springframework.security.oauth2.jwt.Jwt;

@DisplayName("DealerResolver takes the dealer from the token and requires the matching customer role")
class DealerResolverTest {

    @Test
    @DisplayName("dnn-34-0012 with reporting.dnn is dealer DNN-34-0012 of customer DNN")
    void dealerWithMatchingRole() {
        Dealer dealer = DealerResolver.fromToken(token("dnn-34-0012", "reporting.dnn"));
        assertThat(dealer).isEqualTo(new Dealer("DNN-34-0012", "DNN"));
    }

    @Test
    @DisplayName("A dealer name without its customer role is refused")
    void dealerNameWithoutRole() {
        assertThatThrownBy(() -> DealerResolver.fromToken(token("dnn-34-0012", "default-roles-acme")))
                .isInstanceOf(NotADealerException.class)
                .hasMessageContaining("reporting.dnn");
    }

    @Test
    @DisplayName("Another customer's role does not make an NST-named user an NST dealer")
    void roleOfAnotherCustomer() {
        assertThatThrownBy(() -> DealerResolver.fromToken(token("nst-01-0001", "reporting.dnn")))
                .isInstanceOf(NotADealerException.class)
                .hasMessageContaining("reporting.nst");
    }

    @Test
    @DisplayName("Staff users such as ops-editor are not dealers")
    void staffUser() {
        assertThatThrownBy(() -> DealerResolver.fromToken(token("ops-editor", "reporting.editor")))
                .isInstanceOf(NotADealerException.class);
    }

    @Test
    @DisplayName("A token without preferred_username is refused")
    void noUsername() {
        Jwt jwt = Jwt.withTokenValue("t")
                .header("alg", "RS256")
                .subject("user-1")
                .claim("realm_access", Map.of("roles", List.of("reporting.dnn")))
                .issuedAt(Instant.now())
                .expiresAt(Instant.now().plusSeconds(300))
                .build();
        assertThatThrownBy(() -> DealerResolver.fromToken(jwt)).isInstanceOf(NotADealerException.class);
    }

    static Jwt token(String username, String... roles) {
        return Jwt.withTokenValue("t")
                .header("alg", "RS256")
                .subject("user-1")
                .claim("preferred_username", username)
                .claim("azp", "acme-reporting")
                .claim("realm_access", Map.of("roles", List.of(roles)))
                .issuedAt(Instant.now())
                .expiresAt(Instant.now().plusSeconds(300))
                .build();
    }
}
