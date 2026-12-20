package io.tech.siose.acme.reporting.metrics;

import io.tech.siose.acme.reporting.metrics.DealerResolver.NotADealerException;
import org.springframework.http.HttpStatus;
import org.springframework.http.ProblemDetail;
import org.springframework.web.bind.annotation.ExceptionHandler;
import org.springframework.web.bind.annotation.RestControllerAdvice;

/** Answers here, inside the request, instead of through the /error dispatch. */
@RestControllerAdvice
class ErrorHandling {

    @ExceptionHandler(NotADealerException.class)
    ProblemDetail notADealer(NotADealerException e) {
        return ProblemDetail.forStatusAndDetail(HttpStatus.FORBIDDEN, "Not a dealer: " + e.getMessage());
    }

    @ExceptionHandler(IllegalArgumentException.class)
    ProblemDetail badRequest(IllegalArgumentException e) {
        return ProblemDetail.forStatusAndDetail(HttpStatus.BAD_REQUEST, e.getMessage());
    }
}
