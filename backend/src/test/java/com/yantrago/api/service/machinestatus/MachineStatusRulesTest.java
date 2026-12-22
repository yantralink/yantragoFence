package com.yantrago.api.service.machinestatus;

import com.yantrago.api.service.machinestatus.MachineStatusRules.Decision;
import com.yantrago.api.service.machinestatus.MachineStatusRules.State;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.CsvSource;
import org.junit.jupiter.params.provider.ValueSource;

import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.List;

import static com.yantrago.api.service.machinestatus.MachineStatusRules.State.*;
import static java.nio.charset.StandardCharsets.UTF_8;
import static org.junit.jupiter.api.Assertions.*;

class MachineStatusRulesTest {
    static String example() throws IOException {
        return Files.readString(Path.of("../docs/machine-status-rules.example.yml")).replace("\r\n", "\n");
    }

    @ParameterizedTest
    @CsvSource({
            "100,12,true,OFF,OFF", "80,10,false,OFF,OFF", "60,12,true,OFF,OFF", "10,9,false,OFF,OFF",
            "40,9,true,OFF,ON", "40,12,false,OFF,ON", "20,9,true,ON,OFF", "20,12,false,OFF,OFF",
            "0,9.99,true,OFF,OFF", "0,9.99,false,OFF,OFF", "0,10,true,ON,ON", "0,10,false,OFF,ON",
            "0,10.01,true,ON,ON", "0,10.01,false,OFF,ON",
            ",,,UNKNOWN,UNKNOWN", "40,,,OFF,ON", "20,,,UNKNOWN,OFF", "20,,true,ON,OFF",
            "0,,true,UNKNOWN,UNKNOWN", "0,,false,OFF,UNKNOWN", "0,12,,UNKNOWN,ON", "0,9.9,,OFF,OFF",
            "20.5,12,true,UNKNOWN,UNKNOWN", "30,10,true,UNKNOWN,UNKNOWN", "0,NaN,true,UNKNOWN,UNKNOWN",
            "0,Infinity,true,UNKNOWN,UNKNOWN", "0,-1,true,UNKNOWN,UNKNOWN", "0,656,true,UNKNOWN,UNKNOWN"
    })
    void evaluatesPublishedExample(Double battery, Double voltage, Boolean acc, State fault, State charging)
            throws IOException {
        var rules = RuleFileValidator.parse(example().getBytes(UTF_8));
        assertEquals(new Decision(1, fault, charging), rules.evaluate(battery, voltage, acc));
    }

    @Test
    void supportsLegacyMappingWithoutAccOrVoltage() throws IOException {
        String legacy = example().replace("require-acc-on: true", "require-acc-on: false")
                .replace("[20]", "[0, 20, 40]").replace("[40]", "[0, 60]")
                .replace("      - battery-percentages: [0]\n        minimum-voltage: 10.0", "");
        var rules = RuleFileValidator.parse(legacy.getBytes(UTF_8));
        for (int level : List.of(0, 10, 20, 40, 60, 80, 100)) {
            State fault = List.of(0, 20, 40).contains(level) ? ON : OFF;
            State charging = level == 0 || level == 60 ? ON : OFF;
            assertEquals(new Decision(1, fault, charging), rules.evaluate((double) level, null, null));
        }
    }

    @Test
    void disabledRuleIsOffEvenWithoutReadings() throws IOException {
        String disabled = example().replaceFirst("enabled: true", "enabled: false");
        assertEquals(new Decision(1, OFF, UNKNOWN),
                RuleFileValidator.parse(disabled.getBytes(UTF_8)).evaluate(null, null, null));
    }

    @ParameterizedTest
    @ValueSource(strings = {"version: 0", "version: 1.5", "version: '1'", "version: 1\n  version: 2",
            "version: 1\n  typo: 2", "version: 1\n---\nother: false"})
    void rejectsInvalidDocument(String replacement) throws IOException {
        assertInvalid(example().replace("version: 1", replacement));
    }

    @ParameterizedTest
    @ValueSource(strings = {"[30]", "[20, 20]", "[20.5]", "['20']", "[]", "20", "[4294967316]"})
    void rejectsInvalidLevels(String replacement) throws IOException {
        assertInvalid(example().replace("[20]", replacement));
    }

    @ParameterizedTest
    @ValueSource(strings = {"-1", "655.36", "null", ".nan", ".inf", "'10'", "1e999"})
    void rejectsInvalidMinimum(String replacement) throws IOException {
        assertInvalid(example().replace("10.0", replacement));
    }

    @Test
    void rejectsMalformedRules() throws IOException {
        assertInvalid(example().replace("enabled: true", "enabled: 'true'"));
        assertInvalid(example().replace("minimum-voltage", "maximum-voltage"));
        assertInvalid(example().replace("require-acc-on", "require-acc"));
        assertInvalid(example().replace("conditions:", "conditions: []\n    ignored:"));
        assertInvalid(example().substring(0, example().indexOf("conditions:")) + "conditions: []\n"
                + example().substring(example().indexOf("  charging:")));
    }

    private void assertInvalid(String yaml) {
        Throwable error = assertThrows(Exception.class, () -> RuleFileValidator.parse(yaml.getBytes(UTF_8)));
        assertTrue(error instanceof IllegalArgumentException || error instanceof IOException);
    }
}
