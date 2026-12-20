package io.tech.siose.acme.reporting.metrics;

/**
 * A dealer as the token proves it: {@code code} like {@code DNN-34-0012}, {@code customer} like
 * {@code DNN}. Only {@link DealerResolver} creates these, from a validated access token.
 */
record Dealer(String code, String customer) {}
