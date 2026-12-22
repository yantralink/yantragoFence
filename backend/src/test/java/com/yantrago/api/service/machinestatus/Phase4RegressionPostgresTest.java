package com.yantrago.api.service.machinestatus;

import com.fasterxml.jackson.databind.ObjectMapper;
import com.yantrago.api.model.Alert;
import com.yantrago.api.repository.AlertRepository;
import com.yantrago.api.repository.MachineRepository;
import com.yantrago.api.service.CanonicalAlertService;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.condition.EnabledIfEnvironmentVariable;
import org.springframework.data.jpa.repository.support.JpaRepositoryFactory;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.orm.jpa.JpaTransactionManager;
import org.springframework.orm.jpa.LocalContainerEntityManagerFactoryBean;
import org.springframework.orm.jpa.SharedEntityManagerCreator;
import org.springframework.orm.jpa.vendor.HibernateJpaVendorAdapter;

import java.time.Duration;
import java.util.Set;

import static org.junit.jupiter.api.Assertions.assertEquals;

/** Executes the required ten-step regression fixture against real alert persistence. */
@EnabledIfEnvironmentVariable(named = "BR05_TEST_PG_PORT", matches = "[0-9]+")
class Phase4RegressionPostgresTest extends StatusPostgresFixture {
    @Test
    void requiredFixtureCreatesExactlyThreeLogicalOpensAndNoChargingEvents() {
        var factory = new LocalContainerEntityManagerFactoryBean();
        factory.setDataSource(source);
        factory.setPackagesToScan(Alert.class.getPackageName());
        factory.setJpaVendorAdapter(new HibernateJpaVendorAdapter());
        factory.afterPropertiesSet();
        try {
            var entityManagerFactory = factory.getObject();
            var repositories = new JpaRepositoryFactory(SharedEntityManagerCreator.createSharedEntityManager(entityManagerFactory));
            var canonical = new CanonicalAlertService(repositories.getRepository(AlertRepository.class),
                    repositories.getRepository(MachineRepository.class), new JdbcTemplate(source),
                    new ObjectMapper().findAndRegisterModules());
            var ttl = Duration.ofMinutes(15);
            processor = new MachineStatusProcessor(new StatusDeviceRepository(db), store, legacy, canonical, clock,
                    new JpaTransactionManager(entityManagerFactory), Set.of(machine), ttl, ttl, ttl);
            runRequiredFixture();
            assertEquals(3, countAlerts("incident_state='RESOLVED'"));
            assertEquals(0, countAlerts("incident_state='OPEN'"));
            assertEquals(3, countOutbox("event_type='ALERT_TRANSITION'"));
            assertEquals(0, countOutbox("payload->>'alertType' <> 'FENCE_FAULT'"));
        } finally {
            factory.destroy();
        }
    }

    private void runRequiredFixture() {
        send(100d, 12.4, true);
        send(20d, null, null);
        send(20d, null, null);
        send(0d, null, null);
        send(null, null, false);
        send(null, 10d, true);
        send(null, 9.9, null);
        send(null, 10d, null);
        send(40d, null, false);
        send(100d, null, null);
        assertEquals("OFF/OFF", db.queryForObject(
                "SELECT status_fault || '/' || status_charging FROM devices WHERE id=?", String.class, id));
    }

    private int countAlerts(String condition) {
        return db.queryForObject("SELECT count(*) FROM alerts WHERE machine_id=? AND " + condition,
                Integer.class, machine);
    }

    private int countOutbox(String condition) {
        return db.queryForObject("SELECT count(*) FROM event_outbox WHERE organization_id=? AND " + condition,
                Integer.class, org);
    }
}
