package com.yantrago.api.service;

import ch.qos.logback.classic.Logger;
import ch.qos.logback.classic.spi.ILoggingEvent;
import ch.qos.logback.core.read.ListAppender;
import com.sun.net.httpserver.HttpExchange;
import com.sun.net.httpserver.HttpServer;
import com.yantrago.api.config.SmsProperties;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.slf4j.LoggerFactory;

import java.io.IOException;
import java.net.InetSocketAddress;
import java.net.URI;
import java.net.URLDecoder;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.ConcurrentLinkedQueue;
import java.util.stream.Collectors;

import static com.yantrago.api.service.SmsService.Outcome.*;
import static org.assertj.core.api.Assertions.*;

class SmsServiceTest {
    private static final String PHONE = "9000000000";
    private static final String PASSWORD = "fixture+&%=?#";
    private final ConcurrentLinkedQueue<URI> requests = new ConcurrentLinkedQueue<>();
    private HttpServer server;
    private ThreeBitsSmsClient client;
    private SmsService service;
    private volatile int status = 200;

    @BeforeEach
    void start() throws IOException {
        server = HttpServer.create(new InetSocketAddress("127.0.0.1", 0), 0);
        server.createContext("/", this::respond);
        server.start();
        configure(SmsProperties.Provider.THREEBITS);
    }

    private void configure(SmsProperties.Provider provider) {
        var props = new SmsProperties(provider, new SmsProperties.ThreeBits("fixture", PASSWORD, 1));
        client = new ThreeBitsSmsClient(props,
                URI.create("http://127.0.0.1:" + server.getAddress().getPort() + "/api/sendmsg.php"));
        service = new SmsService(client);
    }

    private void respond(HttpExchange exchange) throws IOException {
        requests.add(exchange.getRequestURI());
        if (status == 0) return; // Leave the request unanswered until the deadline.
        try (exchange) {
            if (status == 302) exchange.getResponseHeaders().set("Location", "/redirected");
            byte[] body = "ambiguous provider response".getBytes(StandardCharsets.UTF_8);
            exchange.sendResponseHeaders("GET".equals(exchange.getRequestMethod()) ? status : 405, body.length);
            exchange.getResponseBody().write(body);
        }
    }

    @AfterEach
    void stop() throws IOException {
        server.stop(0);
        client.close();
    }

    @Test
    void sendsOnlyTheSevenApprovedFieldsAndPreservesLeadingZeros() {
        assertThat(service.sendPasswordResetOtp(PHONE, "004821")).isEqualTo(HTTP_SUCCESS);
        assertThat(service.sendPasswordChangedNotice(PHONE)).isEqualTo(HTTP_SUCCESS);
        assertThat(requests).hasSize(2);
        assertTemplate(requests.remove(), "004821 is your OTP to reset your password. It is valid for 5 minutes. "
                + "Do not share this OTP with anyone. - Elecstark Technology https://elecstark.com");
        assertTemplate(requests.remove(), "Your password was changed successfully. If you did not do this, "
                + "contact support immediately. - Elecstark Technology");
    }

    private void assertTemplate(URI uri, String text) {
        assertThat(uri.getPath()).isEqualTo("/api/sendmsg.php");
        assertThat(uri.getRawQuery()).contains("%20").doesNotContain("+");
        var fields = Arrays.stream(uri.getRawQuery().split("&")).map(field -> field.split("=", 2))
                .collect(Collectors.toMap(pair -> pair[0], pair -> URLDecoder.decode(pair[1], StandardCharsets.UTF_8)));
        assertThat(fields).isEqualTo(Map.of("user", "fixture", "pass", PASSWORD, "sender", "ELSTAR",
                "phone", PHONE, "text", text, "priority", "ndnd", "type", "normal"));
    }

    @Test
    void disabledAndInvalidInputsDoNotReachProvider() throws IOException {
        assertThatIllegalArgumentException().isThrownBy(() -> service.sendPasswordResetOtp(PHONE, null));
        assertThatIllegalArgumentException().isThrownBy(() -> service.sendPasswordResetOtp(PHONE, "00482"));
        assertThatIllegalArgumentException().isThrownBy(() -> service.sendPasswordChangedNotice("+91" + PHONE));
        client.close();
        configure(SmsProperties.Provider.NONE);
        assertThat(service.sendPasswordChangedNotice(PHONE)).isEqualTo(DISABLED);
        assertThat(requests).isEmpty();
    }

    @Test
    void doesNotFollowRedirectsOrRetryProviderErrors() {
        for (int code : new int[]{302, 400, 503}) {
            status = code;
            assertThat(service.sendPasswordChangedNotice(PHONE)).isEqualTo(HTTP_ERROR);
        }
        assertThat(requests).hasSize(3);
    }

    @Test
    void timeoutAndSuccessHaveDistinctDispatchIdsWithoutLeakingRequestData() {
        var logger = (Logger) LoggerFactory.getLogger(SmsService.class);
        var capture = new ListAppender<ILoggingEvent>();
        capture.start();
        logger.addAppender(capture);
        try {
            assertThat(service.sendPasswordChangedNotice(PHONE)).isEqualTo(HTTP_SUCCESS);
            status = 0;
            assertThat(service.sendPasswordResetOtp(PHONE, "004821")).isEqualTo(UNKNOWN);
            assertThat(requests).hasSize(2);
            assertThat(capture.list).filteredOn(event -> event.getFormattedMessage().contains("outcome="))
                    .hasSize(2).extracting(event -> event.getArgumentArray()[0])
                    .hasOnlyElementsOfType(UUID.class).doesNotHaveDuplicates();
            assertThat(capture.list).isNotEmpty().allSatisfy(event ->
                    assertThat(event.getFormattedMessage()).doesNotContain(PHONE, "004821", "fixture", "text="));
        } finally {
            logger.detachAppender(capture);
            capture.stop();
        }
    }
}
