package com.yantrago.api.service;

import com.yantrago.api.config.PasswordResetProperties;
import com.yantrago.api.config.SmsProperties;
import jakarta.annotation.PreDestroy;
import org.apache.http.client.config.RequestConfig;
import org.apache.http.client.methods.HttpGet;
import org.apache.http.impl.client.CloseableHttpClient;
import org.apache.http.impl.client.HttpClients;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.context.properties.EnableConfigurationProperties;
import org.springframework.stereotype.Component;
import org.springframework.web.util.UriComponentsBuilder;

import java.io.IOException;
import java.net.URI;
import java.util.concurrent.ScheduledThreadPoolExecutor;
import java.util.concurrent.TimeUnit;

@Component
@EnableConfigurationProperties({SmsProperties.class, PasswordResetProperties.class})
public class ThreeBitsSmsClient {
    private static final URI ENDPOINT = URI.create("http://sms1.3bitstechnologies.com/api/sendmsg.php");
    private final SmsProperties settings;
    private final URI endpoint;
    private final CloseableHttpClient http;
    private final ScheduledThreadPoolExecutor deadlines = new ScheduledThreadPoolExecutor(1);

    @Autowired
    public ThreeBitsSmsClient(SmsProperties settings) {
        this(settings, ENDPOINT);
    }

    ThreeBitsSmsClient(SmsProperties settings, URI endpoint) {
        this.settings = settings;
        this.endpoint = endpoint;
        deadlines.setRemoveOnCancelPolicy(true);
        int millis = settings.threebits().timeoutSeconds() * 1000;
        var config = RequestConfig.custom().setConnectTimeout(millis)
                .setConnectionRequestTimeout(millis).setSocketTimeout(millis).build();
        // This GET sends a billable SMS. A transparent retry could send it twice.
        http = HttpClients.custom().disableAutomaticRetries().disableRedirectHandling()
                .disableCookieManagement().setDefaultRequestConfig(config).build();
    }

    SmsService.Outcome send(String phone, String message) {
        if (settings.provider() != SmsProperties.Provider.THREEBITS) {
            return SmsService.Outcome.DISABLED;
        }
        var request = new HttpGet(buildUri(phone, message));
        var deadline = deadlines.schedule(request::abort, settings.threebits().timeoutSeconds(), TimeUnit.SECONDS);
        try (var response = http.execute(request)) {
            int status = response.getStatusLine().getStatusCode();
            return status >= 200 && status < 300
                    ? SmsService.Outcome.HTTP_SUCCESS : SmsService.Outcome.HTTP_ERROR;
        } catch (IOException ex) {
            // Exception messages may contain the credential-bearing URL.
            return SmsService.Outcome.UNKNOWN;
        } finally {
            deadline.cancel(false);
        }
    }

    private URI buildUri(String phone, String message) {
        return UriComponentsBuilder.fromUri(endpoint)
                .queryParam("user", "{username}").queryParam("pass", "{password}")
                .queryParam("sender", "ELSTAR").queryParam("phone", "{phone}")
                .queryParam("text", "{message}").queryParam("priority", "ndnd")
                .queryParam("type", "normal").encode()
                .buildAndExpand(settings.threebits().username(), settings.threebits().password(), phone, message)
                .toUri();
    }

    @PreDestroy
    void close() throws IOException {
        deadlines.shutdownNow();
        http.close();
    }
}
