package com.yantrago.api.config;

import com.yantrago.api.service.ThreeBitsSmsClient;
import org.junit.jupiter.api.Test;
import org.springframework.boot.test.context.ConfigDataApplicationContextInitializer;
import org.springframework.boot.test.context.runner.ApplicationContextRunner;

import static org.assertj.core.api.Assertions.assertThat;

class RecoveryConfigurationTest {
    private final ApplicationContextRunner runner = new ApplicationContextRunner()
            .withInitializer(new ConfigDataApplicationContextInitializer())
            .withUserConfiguration(ThreeBitsSmsClient.class)
            .withPropertyValues("sms.provider=none", "auth.password-reset.enabled=false",
                    "sms.threebits.username=", "sms.threebits.password=", "auth.password-reset.hmac-secret=");

    @Test
    void disabledModesNeedNoCredentials() {
        runner.run(context -> {
            assertThat(context).hasNotFailed();
            assertThat(context.getBean(PasswordResetProperties.class).otpTtlSeconds()).isEqualTo(300);
            assertThat(context.getBean(SmsProperties.class).threebits().timeoutSeconds()).isEqualTo(15);
        });
    }

    @Test
    void enabledModesRequireSecrets() {
        runner.withPropertyValues("sms.provider=threebits").run(context -> assertThat(context).hasFailed());
        runner.withPropertyValues("auth.password-reset.enabled=true", "auth.password-reset.sends-per-minute=10",
                "auth.password-reset.daily-sms-budget=100", "auth.password-reset.completions-per-minute=20")
                .run(context -> assertThat(context).hasFailed());
        runner.withPropertyValues("auth.password-reset.enabled=true", "auth.password-reset.daily-sms-budget=0",
                "auth.password-reset.hmac-secret=synthetic-secret-for-only-configuration-testing")
                .run(context -> assertThat(context).hasFailed());
    }

    @Test
    void resendMustBeAvailableBeforeExpiry() {
        runner.withPropertyValues("auth.password-reset.resend-cooldown-seconds=300")
                .run(context -> assertThat(context).hasFailed());
    }

    @Test
    void credentialsBindWithoutAppearingInPropertyStrings() {
        runner.withPropertyValues("sms.provider=threebits", "sms.threebits.username=synthetic-user",
                "auth.password-reset.completions-per-minute=20",
                "sms.threebits.password=synthetic-password", "auth.password-reset.enabled=true",
                "auth.password-reset.sends-per-minute=10", "auth.password-reset.daily-sms-budget=100",
                "auth.password-reset.hmac-secret=synthetic-secret-for-only-configuration-testing").run(context -> {
            assertThat(context).hasNotFailed();
            assertThat(context.getBean(SmsProperties.class).toString()).doesNotContain("synthetic");
            assertThat(context.getBean(PasswordResetProperties.class).toString()).doesNotContain("synthetic");
        });
    }
}
