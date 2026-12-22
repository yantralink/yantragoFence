package com.yantrago.api.queue;

import com.yantrago.shared.queue.QueueNames;
import com.yantrago.shared.queue.TelemetryMessage;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.amqp.ImmediateRequeueAmqpException;
import org.springframework.amqp.core.MessageDeliveryMode;
import org.springframework.amqp.rabbit.connection.CorrelationData;
import org.springframework.amqp.rabbit.core.RabbitAdmin;
import org.springframework.amqp.rabbit.core.RabbitTemplate;
import org.springframework.boot.actuate.health.Health;
import org.springframework.boot.actuate.health.HealthIndicator;
import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.stereotype.Component;

import java.util.concurrent.TimeUnit;

/** Confirm a persistent copy before the listener acknowledges the original delivery. */
@Component("telemetry-recovery")
@ConditionalOnProperty(name = "machine-status.processing-enabled", havingValue = "true")
public class TelemetryRecovery implements HealthIndicator {
    private static final Logger log = LoggerFactory.getLogger(TelemetryRecovery.class);
    private final RabbitTemplate rabbit;
    private final RabbitAdmin admin;

    public TelemetryRecovery(RabbitTemplate rabbit, RabbitAdmin admin) {
        this.rabbit = rabbit;
        this.admin = admin;
    }

    void park(TelemetryMessage packet, RuntimeException failure) {
        var correlation = new CorrelationData();
        try {
            rabbit.convertAndSend("", QueueNames.TELEMETRY_DLQ, packet, message -> {
                var properties = message.getMessageProperties();
                properties.setDeliveryMode(MessageDeliveryMode.PERSISTENT);
                properties.setHeader("failure-type", failure.getClass().getSimpleName());
                properties.setHeader("source-queue", QueueNames.TELEMETRY_QUEUE);
                return message;
            }, correlation);
            var confirm = correlation.getFuture().get(5, TimeUnit.SECONDS);
            if (!confirm.isAck() || correlation.getReturned() != null) {
                throw new IllegalStateException("Telemetry DLQ publish rejected or returned");
            }
            log.error("Telemetry parked for device={} after retries", packet.getDeviceId(), failure);
        } catch (Exception ex) {
            if (ex instanceof InterruptedException) Thread.currentThread().interrupt();
            throw new ImmediateRequeueAmqpException("Telemetry DLQ handoff not confirmed", ex);
        }
    }

    @Override
    public Health health() {
        var info = admin.getQueueInfo(QueueNames.TELEMETRY_DLQ);
        if (info == null) return Health.status("UNAVAILABLE").build();
        return Health.status(info.getMessageCount() == 0 ? "UP" : "DEGRADED")
                .withDetail("pending", info.getMessageCount()).build();
    }
}
