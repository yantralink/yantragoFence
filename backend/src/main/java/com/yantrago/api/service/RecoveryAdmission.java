package com.yantrago.api.service;

import com.yantrago.api.config.PasswordResetProperties;
import com.yantrago.api.config.SmsProperties;
import com.yantrago.api.exception.PasswordResetException;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.dao.DataAccessException;
import org.springframework.data.redis.core.StringRedisTemplate;
import org.springframework.data.redis.core.script.DefaultRedisScript;
import org.springframework.stereotype.Service;

import java.util.List;

import static com.yantrago.api.exception.PasswordResetException.Code.*;

@Service
public class RecoveryAdmission {
    private static final Logger log = LoggerFactory.getLogger(RecoveryAdmission.class);
    // Check and reserve all applicable counters together, without extending the window on rejection.
    private static final DefaultRedisScript<Long> RESERVE = new DefaultRedisScript<>("""
            local wait = 0
            for i,key in ipairs(KEYS) do
              if tonumber(redis.call('GET', key) or '0') >= tonumber(ARGV[i+1]) then
                wait = math.max(wait, 1, math.ceil(redis.call('PTTL', key) / 1000))
              end
            end
            if wait > 0 then return wait end
            for _,key in ipairs(KEYS) do
              if redis.call('INCR', key) == 1 then redis.call('EXPIRE', key, ARGV[1]) end
            end
            return 0
            """, Long.class);

    private final StringRedisTemplate redis;
    private final PasswordResetProperties policy;
    private final SmsProperties sms;

    public RecoveryAdmission(StringRedisTemplate redis, PasswordResetProperties policy, SmsProperties sms) {
        this.redis = redis;
        this.policy = policy;
        this.sms = sms;
    }

    public void admit(String ip) {
        if (!policy.enabled()) throw new PasswordResetException(RECOVERY_DISABLED);
        if (sms.provider() != SmsProperties.Provider.THREEBITS) throw new PasswordResetException(SMS_UNAVAILABLE);
        admitWindow("yantrago:{recovery}:sends", ip, policy.sendsPerMinute(), "5", SMS_UNAVAILABLE);
    }

    public void admitCompletion(String ip) {
        if (!policy.enabled()) throw new PasswordResetException(RECOVERY_DISABLED);
        // A provider outage does not invalidate codes already in customers' hands.
        admitWindow("yantrago:{recovery}:completion", ip, policy.completionsPerMinute(), "10", RECOVERY_UNAVAILABLE);
    }

    private void admitWindow(String global, String ip, int limit, String ipLimit, PasswordResetException.Code failure) {
        if (policy.perIpEnabled()) {
            reserve(failure, List.of(global, global + ":" + ip), "60", String.valueOf(limit), ipLimit);
        } else {
            reserve(failure, List.of(global), "60", String.valueOf(limit));
        }
    }

    public void reserveSms() {
        // Reserve for decoys too: budget exhaustion must not reveal account eligibility.
        reserve(SMS_UNAVAILABLE, List.of("yantrago:{recovery}:otp-budget"), "86400", String.valueOf(policy.dailySmsBudget()));
    }

    private void reserve(PasswordResetException.Code failure, List<String> keys, String... args) {
        try {
            Long wait = redis.execute(RESERVE, keys, (Object[]) args);
            if (wait == null) throw new PasswordResetException(failure);
            if (wait > 0) throw PasswordResetException.limited(wait);
        } catch (DataAccessException ex) {
            log.warn("Recovery admission unavailable: {}", ex.getClass().getSimpleName());
            throw new PasswordResetException(failure);
        }
    }
}
