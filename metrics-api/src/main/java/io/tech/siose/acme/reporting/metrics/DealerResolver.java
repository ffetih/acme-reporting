package io.tech.siose.acme.reporting.metrics;

import java.util.Locale;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import org.springframework.security.oauth2.jwt.Jwt;

/**
 * Works out the dealer from the access token, and from nothing else.
 *
 * <p>The username is the dealer code ({@code dnn-34-0012}: Keycloak stores it in lower case). Its
 * prefix names the customer, and the token must also carry that customer's tenant role
 * ({@code reporting.dnn}). A name alone is not enough: an Acme user called {@code nst-01-0001}
 * without {@code reporting.nst} is not an NST dealer.
 */
final class DealerResolver {

    private static final Pattern DEALER_CODE = Pattern.compile("^([A-Z]{3})-\\d{2}-\\d{4}$");

    private DealerResolver() {}

    static Dealer fromToken(Jwt jwt) {
        String username = jwt.getClaimAsString("preferred_username");
        if (username == null || username.isBlank()) {
            throw new NotADealerException("the token has no preferred_username");
        }
        String code = username.toUpperCase(Locale.ROOT);
        Matcher matcher = DEALER_CODE.matcher(code);
        if (!matcher.matches()) {
            throw new NotADealerException("'" + username + "' is not a dealer username");
        }
        String customer = matcher.group(1);
        String requiredRole = "reporting." + customer.toLowerCase(Locale.ROOT);
        if (!SecurityConfiguration.realmRoles(jwt).contains(requiredRole)) {
            throw new NotADealerException("the token lacks the role " + requiredRole);
        }
        return new Dealer(code, customer);
    }

    static final class NotADealerException extends RuntimeException {
        NotADealerException(String message) {
            super(message);
        }
    }
}
