package io.tech.siose.acme.reporting.metrics;

import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.verifyNoInteractions;
import static org.mockito.Mockito.when;
import static org.springframework.security.test.web.servlet.request.SecurityMockMvcRequestPostProcessors.jwt;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

import io.tech.siose.acme.reporting.metrics.MetricsRepository.Summary;
import java.math.BigDecimal;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.webmvc.test.autoconfigure.WebMvcTest;
import org.springframework.context.annotation.Import;
import org.springframework.security.oauth2.jwt.JwtDecoder;
import org.springframework.test.context.TestPropertySource;
import org.springframework.test.context.bean.override.mockito.MockitoBean;
import org.springframework.test.web.servlet.MockMvc;

@WebMvcTest(MetricsController.class)
@Import({SecurityConfiguration.class, ErrorHandling.class})
@TestPropertySource(properties = "metrics.zone=Europe/Istanbul")
@DisplayName("MetricsController serves only the dealer in the token")
class MetricsControllerTest {

    private static final Dealer DNN_34_0012 = new Dealer("DNN-34-0012", "DNN");

    @Autowired
    private MockMvc mockMvc;

    @MockitoBean
    private MetricsRepository repository;

    @MockitoBean
    private JwtDecoder jwtDecoder;

    @Test
    @DisplayName("No token: 401, and the database is not touched")
    void noToken() throws Exception {
        mockMvc.perform(get("/v1/me/summary")).andExpect(status().isUnauthorized());
        verifyNoInteractions(repository);
    }

    @Test
    @DisplayName("A staff token (ops-editor) is not a dealer: 403")
    void staffIsNotADealer() throws Exception {
        mockMvc.perform(get("/v1/me/summary")
                        .with(jwt().jwt(DealerResolverTest.token("ops-editor", "reporting.editor"))))
                .andExpect(status().isForbidden());
        verifyNoInteractions(repository);
    }

    @Test
    @DisplayName("/v1/me names the dealer and customer from the token")
    void me() throws Exception {
        mockMvc.perform(get("/v1/me").with(jwt().jwt(DealerResolverTest.token("dnn-34-0012", "reporting.dnn"))))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.dealer").value("DNN-34-0012"))
                .andExpect(jsonPath("$.customer").value("DNN"))
                .andExpect(jsonPath("$.authorizedParty").value("acme-reporting"));
    }

    @Test
    @DisplayName("A dealer=... parameter is ignored: the summary is the token's dealer")
    void dealerParameterIsIgnored() throws Exception {
        when(repository.summary(eq(DNN_34_0012), any(), any()))
                .thenReturn(new Summary(44, new BigDecimal("256000.00"), new BigDecimal("6.80")));

        mockMvc.perform(get("/v1/me/summary")
                        .param("dealer", "DNN-06-0003")
                        .with(jwt().jwt(DealerResolverTest.token("dnn-34-0012", "reporting.dnn"))))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.deliveries").value(44));

        verify(repository).summary(eq(DNN_34_0012), any(), any());
        verify(repository, never()).summary(eq(new Dealer("DNN-06-0003", "DNN")), any(), any());
    }

    @Test
    @DisplayName("A limit above 100 is a 400")
    void limitTooLarge() throws Exception {
        mockMvc.perform(get("/v1/me/deliveries")
                        .param("limit", "1000")
                        .with(jwt().jwt(DealerResolverTest.token("dnn-34-0012", "reporting.dnn"))))
                .andExpect(status().isBadRequest());
    }
}
