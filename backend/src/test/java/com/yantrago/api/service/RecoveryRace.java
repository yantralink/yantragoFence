package com.yantrago.api.service;

import com.yantrago.api.exception.PasswordResetException;

import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.concurrent.Callable;
import java.util.concurrent.CyclicBarrier;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;

import static org.assertj.core.api.Assertions.assertThat;

final class RecoveryRace {
    private RecoveryRace() {}

    static String oneWinner(Callable<String> action) throws Exception {
        List<String> values = run(2, () -> {
            try {
                return action.call();
            } catch (PasswordResetException ex) {
                return "rejected";
            }
        });
        assertThat(values).containsOnlyOnce("rejected");
        return values.stream().filter(v -> !v.equals("rejected")).findFirst().orElseThrow();
    }

    static List<String> run(int count, Callable<String> action) throws Exception {
        return run(Collections.nCopies(count, action));
    }

    static <T> List<T> run(List<Callable<T>> actions) throws Exception {
        var pool = Executors.newFixedThreadPool(actions.size());
        var barrier = new CyclicBarrier(actions.size());
        var tasks = actions.stream().<Callable<T>>map(action -> () -> {
            barrier.await(5, TimeUnit.SECONDS);
            return action.call();
        }).toList();
        try {
            var results = pool.invokeAll(tasks, 12, TimeUnit.SECONDS);
            var values = new ArrayList<T>();
            for (var result : results) values.add(result.get());
            return values;
        } finally {
            pool.shutdownNow();
        }
    }
}
