package com.yantrago.api.queue;

import com.yantrago.api.config.RabbitMqConfig;
import com.yantrago.shared.queue.QueueNames;
import com.yantrago.shared.queue.TelemetryMessage;
import org.junit.jupiter.api.Test;
import org.springframework.amqp.ImmediateRequeueAmqpException;
import org.springframework.amqp.core.Message;
import org.springframework.amqp.core.MessageDeliveryMode;
import org.springframework.amqp.core.MessagePostProcessor;
import org.springframework.amqp.core.ReturnedMessage;
import org.springframework.amqp.rabbit.connection.CorrelationData;
import org.springframework.amqp.rabbit.core.RabbitAdmin;
import org.springframework.amqp.rabbit.core.RabbitTemplate;

import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.Mockito.*;

class TelemetryRecoveryTest {
    private final RabbitTemplate rabbit = mock(RabbitTemplate.class);
    private final TelemetryRecovery recovery = new TelemetryRecovery(rabbit, mock(RabbitAdmin.class));
    private final TelemetryMessage packet = new TelemetryMessage();
    private final RuntimeException failure = new IllegalStateException("database unavailable");

    private void broker(boolean ack, boolean returned) {
        doAnswer(call -> {
            MessagePostProcessor post = call.getArgument(3);
            var message = post.postProcessMessage(new Message(new byte[0]));
            assertEquals(MessageDeliveryMode.PERSISTENT, message.getMessageProperties().getDeliveryMode());
            assertEquals(QueueNames.TELEMETRY_QUEUE, message.getMessageProperties().getHeader("source-queue"));
            CorrelationData correlation = call.getArgument(4);
            if (returned) correlation.setReturned(new ReturnedMessage(message, 312, "NO_ROUTE", "", "missing"));
            correlation.getFuture().complete(new CorrelationData.Confirm(ack, null));
            return null;
        }).when(rabbit).convertAndSend(eq(""), eq(QueueNames.TELEMETRY_DLQ), same(packet),
                any(MessagePostProcessor.class), any(CorrelationData.class));
    }

    @Test
    void confirmedDurableCopyAllowsListenerReturn() {
        var config = new RabbitMqConfig();
        assertTrue(config.telemetryDlq().isDurable());
        assertEquals(QueueNames.TELEMETRY_DLQ, config.telemetryDlq().getName());
        assertTrue(config.telemetryQueue().getArguments().isEmpty());
        broker(true, false);
        assertDoesNotThrow(() -> recovery.park(packet, failure));
    }

    @Test
    void evenAnAckDoesNotAcceptAnUnroutableCopy() {
        broker(true, true);
        assertThrows(ImmediateRequeueAmqpException.class, () -> recovery.park(packet, failure));
    }

    @Test
    void negativeConfirmRequeuesOriginal() {
        broker(false, false);
        assertThrows(ImmediateRequeueAmqpException.class, () -> recovery.park(packet, failure));
    }
}
