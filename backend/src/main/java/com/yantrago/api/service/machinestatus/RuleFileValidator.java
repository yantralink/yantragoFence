package com.yantrago.api.service.machinestatus;

import com.fasterxml.jackson.core.StreamReadFeature;
import com.fasterxml.jackson.databind.DeserializationFeature;
import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.fasterxml.jackson.dataformat.yaml.YAMLFactory;
import com.yantrago.api.service.machinestatus.MachineStatusRules.Condition;
import com.yantrago.api.service.machinestatus.MachineStatusRules.Rule;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;

import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.HashSet;
import java.util.Set;

/** Parse a bounded data tree only; never instantiate classes named by YAML. */
public final class RuleFileValidator {
    private static final Logger log = LoggerFactory.getLogger(RuleFileValidator.class);
    private static final int MAX_BYTES = 16 * 1024;
    private static final ObjectMapper YAML = new ObjectMapper(YAMLFactory.builder()
            .enable(StreamReadFeature.STRICT_DUPLICATE_DETECTION).build())
            .enable(DeserializationFeature.FAIL_ON_TRAILING_TOKENS);

    private RuleFileValidator() {}

    public static void main(String[] args) throws IOException {
        require(args.length == 1, "Expected a single YAML path");
        MachineStatusRules rules = parse(read(Path.of(args[0])));
        log.info("Valid BR05 machine status rules: version={}", rules.version());
    }

    static byte[] read(Path path) throws IOException {
        require(Files.isRegularFile(path), "Rules file missing or not regular");
        try (var input = Files.newInputStream(path)) {
            byte[] bytes = input.readNBytes(MAX_BYTES + 1);
            require(bytes.length <= MAX_BYTES, "Rules file exceeds 16 KiB");
            return bytes;
        }
    }

    static MachineStatusRules parse(byte[] content) throws IOException {
        JsonNode root = YAML.readTree(content);
        fields(root, "root", "machine-status");
        JsonNode config = root.path("machine-status");
        fields(config, "machine-status", "version", "fence-fault", "charging");
        JsonNode version = config.path("version");
        require(version.isIntegralNumber() && version.canConvertToLong() && version.longValue() > 0,
                "version must be a positive integer");
        return new MachineStatusRules(version.longValue(),
                rule(config.path("fence-fault"), "fence-fault"), rule(config.path("charging"), "charging"));
    }

    private static Rule rule(JsonNode node, String name) {
        fields(node, name, "enabled", "require-acc-on", "conditions");
        require(node.path("enabled").isBoolean() && node.path("require-acc-on").isBoolean(),
                name + ": enabled and require-acc-on must be booleans");
        boolean enabled = node.get("enabled").booleanValue();
        JsonNode array = node.path("conditions");
        require(array.isArray() && (!enabled || !array.isEmpty()), name + ": expected conditions array");
        var conditions = new ArrayList<Condition>();
        for (JsonNode item : array) conditions.add(condition(item, name));
        return new Rule(enabled, node.get("require-acc-on").booleanValue(), conditions);
    }

    private static Condition condition(JsonNode node, String name) {
        fields(node, name, "battery-percentages", "minimum-voltage");
        JsonNode array = node.path("battery-percentages");
        require(array.isArray() && !array.isEmpty(), name + ": expected nonempty battery-percentages");
        var levels = new HashSet<Integer>();
        for (JsonNode value : array) {
            require(value.isIntegralNumber() && value.canConvertToInt()
                    && MachineStatusRules.LEVELS.contains(value.intValue()) && levels.add(value.intValue()),
                    name + ": unsupported or duplicate BR05 level");
        }
        JsonNode voltage = node.get("minimum-voltage");
        if (voltage == null) return new Condition(levels, null);
        require(voltage.isNumber() && voltage.doubleValue() >= 0
                && voltage.doubleValue() <= MachineStatusRules.MAX_VOLTAGE,
                name + ": minimum-voltage must be between 0 and 655.35 V");
        return new Condition(levels, voltage.doubleValue());
    }

    private static void fields(JsonNode node, String name, String... keys) {
        require(node != null && node.isObject(), name + ": expected mapping");
        Set<String> allowed = Set.of(keys);
        node.fieldNames().forEachRemaining(key -> require(allowed.contains(key), name + ": unexpected field " + key));
    }

    private static void require(boolean valid, String message) {
        if (!valid) throw new IllegalArgumentException(message);
    }
}
