package com.yantrago.api.service;

import com.yantrago.api.config.PasswordResetProperties;
import com.yantrago.api.config.SmsProperties;
import com.yantrago.api.exception.PasswordResetException;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.condition.EnabledIfEnvironmentVariable;
import org.springframework.data.redis.RedisConnectionFailureException;
import org.springframework.data.redis.connection.lettuce.LettuceConnectionFactory;
import org.springframework.data.redis.core.StringRedisTemplate;
import org.springframework.data.redis.core.script.RedisScript;
import org.springframework.data.redis.serializer.StringRedisSerializer;

import java.time.Duration;
import java.util.UUID;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;
import static org.mockito.Mockito.*;

class RecoveryAdmissionTest {
    private final SmsProperties enabled = new SmsProperties(SmsProperties.Provider.THREEBITS,
            new SmsProperties.ThreeBits("fixture", "fixture", 15));

    @Test
    void disabledProviderAndRecoveryStopBeforeRedis() {
        var redis = mock(StringRedisTemplate.class);
        var none = new SmsProperties(SmsProperties.Provider.NONE, enabled.threebits());
        var disabled = new RecoveryAdmission(redis, mock(PasswordResetProperties.class), enabled);
        var unavailable = new RecoveryAdmission(redis, policy(false), none);
        assertError(() -> disabled.admit("127.0.0.1"), "RECOVERY_DISABLED");
        assertError(() -> disabled.admitCompletion("127.0.0.1"), "RECOVERY_DISABLED");
        assertError(() -> unavailable.admit("127.0.0.1"), "SMS_UNAVAILABLE");
        verifyNoInteractions(redis);
    }

    @Test
    void failsClosedWhenRedisIsUnavailable() {
        var redis = mock(StringRedisTemplate.class);
        when(redis.execute(org.mockito.ArgumentMatchers.<RedisScript<Long>>any(), anyList(), any(Object[].class)))
                .thenThrow(new RedisConnectionFailureException("offline"));
        var service = new RecoveryAdmission(redis, policy(false), enabled);
        assertError(() -> service.admit("127.0.0.1"), "SMS_UNAVAILABLE");
        assertError(service::reserveSms, "SMS_UNAVAILABLE");
        assertError(() -> service.admitCompletion("127.0.0.1"), "RECOVERY_UNAVAILABLE");
    }

    @Test
    @EnabledIfEnvironmentVariable(named = "RECOVERY_TEST_REDIS_PORT", matches = "[0-9]+")
    void replicasShareLimitsAndIpRejectionsDoNotConsumeTheGlobalAllowance() {
        var factory = new LettuceConnectionFactory("127.0.0.1", Integer.parseInt(System.getenv("RECOVERY_TEST_REDIS_PORT")));
        factory.afterPropertiesSet();
        try {
            var redis = new StringRedisTemplate(factory);
            String prefix = UUID.randomUUID() + ":";
            redis.setKeySerializer(new StringRedisSerializer() {
                @Override
                public byte[] serialize(String key) { return super.serialize(prefix + key); }
            });
            var first = new RecoveryAdmission(redis, policy(true), enabled);
            var second = new RecoveryAdmission(redis, policy(true), enabled);
            for (int i = 0; i < 5; i++) first.admit("127.0.0.1");
            assertError(() -> second.admit("127.0.0.1"), "OTP_RATE_LIMITED");
            second.admit("127.0.0.2");
            assertError(() -> first.admit("127.0.0.3"), "OTP_RATE_LIMITED");
            redis.expire("yantrago:{recovery}:sends", Duration.ofSeconds(10));
            assertThatThrownBy(() -> first.admit("127.0.0.1"))
                    .isInstanceOfSatisfying(PasswordResetException.class, ex -> assertThat(ex.retryAfter()).isGreaterThan(10));
            first.reserveSms();
            assertError(second::reserveSms, "OTP_RATE_LIMITED");
            var offline = new RecoveryAdmission(redis, policy(true), new SmsProperties(SmsProperties.Provider.NONE,
                    enabled.threebits()));
            for (int i = 0; i < 10; i++) offline.admitCompletion("127.0.0.1");
            assertError(() -> first.admitCompletion("127.0.0.1"), "OTP_RATE_LIMITED");
            second.admitCompletion("127.0.0.2");
            assertError(() -> first.admitCompletion("127.0.0.3"), "OTP_RATE_LIMITED");
        } finally {
            factory.destroy();
        }
    }

    private PasswordResetProperties policy(boolean perIp) {
        return new PasswordResetProperties(true, "synthetic-secret-for-testing-admission", 300, 300,
                3, 60, 3, 5, 6, 1, perIp, 11);
    }

    private void assertError(Runnable action, String code) {
        assertThatThrownBy(action::run).isInstanceOfSatisfying(PasswordResetException.class, ex -> {
            assertThat(ex.body()).containsEntry("code", code);
            if (code.equals("OTP_RATE_LIMITED")) assertThat(ex.retryAfter()).isPositive();
        });
    }
}
