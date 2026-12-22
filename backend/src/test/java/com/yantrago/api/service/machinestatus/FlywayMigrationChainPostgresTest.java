package com.yantrago.api.service.machinestatus;

import org.flywaydb.core.Flyway;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.condition.EnabledIfEnvironmentVariable;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.datasource.DriverManagerDataSource;

import java.nio.file.Files;
import java.sql.DriverManager;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.*;
import static org.junit.jupiter.api.Assumptions.assumeTrue;

/** Verifies the complete production migration chain on a disposable local PostgreSQL cluster. */
@EnabledIfEnvironmentVariable(named = "BR05_TEST_PG_PORT", matches = "[0-9]+")
class FlywayMigrationChainPostgresTest {
    private static final String MIGRATIONS = "filesystem:../database/migrations";

    private String url() {
        return "jdbc:postgresql://127.0.0.1:" + System.getenv("BR05_TEST_PG_PORT") + "/postgres";
    }

    private String schema(String prefix) {
        return prefix + UUID.randomUUID().toString().replace("-", "");
    }

    private void createSchema(String schema) throws Exception {
        try (var connection = DriverManager.getConnection(url(), "postgres", "");
             var statement = connection.createStatement()) {
            try {
                statement.execute("CREATE EXTENSION IF NOT EXISTS postgis");
            } catch (java.sql.SQLException ex) {
                assumeTrue(false, "PostGIS is unavailable in the disposable cluster: " + ex.getMessage());
            }
            statement.execute("CREATE SCHEMA " + schema);
        }
    }

    private void createPlainSchema(String schema) throws Exception {
        try (var connection = DriverManager.getConnection(url(), "postgres", "");
             var statement = connection.createStatement()) {
            statement.execute("CREATE SCHEMA " + schema);
        }
    }

    private Flyway flyway(String schema) {
        return flyway(schema, null);
    }

    private Flyway flyway(String schema, String target) {
        return flyway(schema, target, MIGRATIONS);
    }

    private Flyway flyway(String schema, String target, String location) {
        var configuration = Flyway.configure()
                .dataSource(url() + "?currentSchema=" + schema, "postgres", "")
                .locations(location)
                .schemas(schema)
                .defaultSchema(schema);
        if (target != null) configuration.target(target);
        return configuration.load();
    }

    @Test
    void cleanInstallReachesV65() throws Exception {
        var schema = schema("br05clean");
        createSchema(schema);
        var result = flyway(schema).migrate();
        assertTrue(result.success);
        assertEquals("65", result.targetSchemaVersion);

        var db = new JdbcTemplate(new DriverManagerDataSource(url() + "?currentSchema=" + schema, "postgres", ""));
        assertEquals(4, db.queryForObject(
                "SELECT count(*) FROM information_schema.columns WHERE table_schema=? AND table_name='devices' "
                        + "AND column_name IN ('status_fault','status_charging','status_revision','status_bound_at')",
                Integer.class, schema));
        assertEquals(2, db.queryForObject(
                "SELECT count(*) FROM pg_trigger t JOIN pg_class c ON c.oid=t.tgrelid JOIN pg_namespace n ON n.oid=c.relnamespace "
                        + "WHERE n.nspname=? AND c.relname='devices' AND t.tgname IN "
                        + "('initialize_br05_binding_before_insert','reset_br05_binding_before_update')",
                Integer.class, schema));
    }

    @Test
    void v64ToV65BackfillsExistingBindingsAndInitializesNewRows() throws Exception {
        var schema = schema("br05upgrade");
        createSchema(schema);
        assertTrue(flyway(schema, "64").migrate().success);

        var db = new JdbcTemplate(new DriverManagerDataSource(url() + "?currentSchema=" + schema, "postgres", ""));
        var org = UUID.randomUUID();
        var machine = UUID.randomUUID();
        var existing = UUID.randomUUID();
        db.update("INSERT INTO organizations(id, name, slug) VALUES (?, 'upgrade', ?)", org, org);
        db.update("INSERT INTO machines(id, organization_id, name, machine_id) VALUES (?, ?, 'upgrade', ?)",
                machine, org, machine.toString().substring(0, 18));
        db.update("INSERT INTO devices(id, organization_id, machine_id, imei, protocol_type) VALUES (?, ?, ?, ?, 'CONCOX_V5')",
                existing, org, machine, existing.toString().substring(0, 18));

        assertTrue(flyway(schema).migrate().success);
        assertNotNull(db.queryForObject("SELECT status_bound_at FROM devices WHERE id=?", java.time.OffsetDateTime.class, existing));
        assertEquals("UNKNOWN", db.queryForObject("SELECT status_fault FROM devices WHERE id=?", String.class, existing));

        var replacement = UUID.randomUUID();
        db.update("INSERT INTO devices(id, organization_id, machine_id, imei, protocol_type) VALUES (?, ?, ?, ?, 'CONCOX_V5')",
                replacement, org, machine, replacement.toString().substring(0, 18));
        assertNotNull(db.queryForObject("SELECT status_bound_at FROM devices WHERE id=?", java.time.OffsetDateTime.class, replacement));
    }

    @Test
    void previousArtifactIgnoresSuccessfullyAppliedFutureMigration() throws Exception {
        var schema = schema("br05rollback");
        createPlainSchema(schema);
        var current = Files.createTempDirectory("br05-flyway-current");
        var previous = Files.createTempDirectory("br05-flyway-previous");
        Files.writeString(current.resolve("V1__probe_one.sql"), "CREATE TABLE rollback_probe_one(id integer);");
        Files.writeString(current.resolve("V2__probe_two.sql"), "CREATE TABLE rollback_probe_two(id integer);");
        Files.copy(current.resolve("V1__probe_one.sql"), previous.resolve("V1__probe_one.sql"));

        String currentLocation = "filesystem:" + current.toAbsolutePath().toString().replace('\\', '/');
        String previousLocation = "filesystem:" + previous.toAbsolutePath().toString().replace('\\', '/');
        assertTrue(flyway(schema, null, currentLocation).migrate().success);

        // Flyway's default '*:future' ignore pattern is the rollback compatibility
        // mechanism for an additive migration such as V65. A regression here means
        // the previous backend artifact would refuse to boot after V65 is applied.
        assertTrue(flyway(schema, null, previousLocation).migrate().success);
    }
}
