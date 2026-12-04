package io.github.ccch1mneyyy.dsh_app.phone;

import android.content.Context;
import android.content.ContextWrapper;
import android.content.SharedPreferences;
import android.test.AndroidTestCase;
import android.text.TextUtils;

import java.lang.reflect.Proxy;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.UUID;

public class CompanionScreenQuotaClockTest extends AndroidTestCase {
    private static final long HOUR = 3_600_000L;
    private String name;
    private SharedPreferences prefs;
    private Context isolated;

    @Override
    protected void setUp() throws Exception {
        super.setUp();
        name = "screen-quota-test-" + UUID.randomUUID();
        prefs = getContext().getSharedPreferences(name, Context.MODE_PRIVATE);
        isolated = new ContextWrapper(getContext()) {
            @Override
            public SharedPreferences getSharedPreferences(String key, int mode) {
                return prefs;
            }
        };
    }

    @Override
    protected void tearDown() throws Exception {
        getContext().deleteSharedPreferences(name);
        super.tearDown();
    }

    private void seed(List<Long> times) {
        assertTrue(prefs.edit().putInt("serious_per_hour", 10)
                .putString("serious", TextUtils.join(",", times)).commit());
    }

    private List<Long> times() {
        List<Long> times = new ArrayList<>();
        for (String entry : prefs.getString("serious", "").split(",")) {
            if (!entry.isEmpty()) times.add(Long.parseLong(entry));
        }
        return times;
    }

    public void testCorrectedClockStopsBlockingAfterOneHourAndReopensWithoutNewCharges() {
        long now = System.currentTimeMillis();
        seed(Collections.nCopies(10, now + 48 * HOUR));
        ScreenSettings settings = new ScreenSettings(isolated);
        assertTrue(settings.permit("cheap"));
        assertFalse(settings.permit("serious"));
        List<Long> first = times();
        assertEquals(10, first.size());
        assertFalse(settings.permit("serious"));
        assertFalse(new ScreenSettings(isolated).permit("serious"));
        assertEquals(first, times());

        // Age exactly the persisted slots as if the corrected clock advanced.
        List<Long> later = new ArrayList<>();
        for (long time : first) later.add(time - HOUR - 1000);
        seed(later);
        ScreenSettings fresh = new ScreenSettings(isolated);
        assertTrue("a fresh owner can speak after a full corrected hour", fresh.permit("serious"));
        assertTrue(fresh.shown());
        assertEquals(1, times().size());
    }

    public void testOnlyFutureTimesMoveAndNormalForwardTimeExpiresOldSlots() {
        long now = System.currentTimeMillis();
        List<Long> mixed = new ArrayList<>(Collections.nCopies(8, now - HOUR / 2));
        mixed.add(now + HOUR);
        mixed.add(now + 2 * HOUR);
        seed(mixed);
        assertFalse(new ScreenSettings(isolated).permit("serious"));
        List<Long> saved = times();
        assertEquals(mixed.subList(0, 8), saved.subList(0, 8));
        assertEquals(10, saved.size());
        for (long time : saved.subList(8, 10)) assertTrue(time >= now && time <= System.currentTimeMillis());

        seed(Collections.nCopies(10, now - HOUR / 2));
        assertFalse(new ScreenSettings(isolated).permit("serious"));
        assertEquals(Collections.nCopies(10, now - HOUR / 2), times());
        seed(Collections.nCopies(10, now - 2 * HOUR));
        ScreenSettings expired = new ScreenSettings(isolated);
        assertTrue(expired.permit("serious"));
        assertTrue(expired.shown());
        assertEquals(1, times().size());
    }

    public void testDeniedReservationRetriesTheSameCorrectionAfterWriteFailure() {
        long future = System.currentTimeMillis() + 48 * HOUR;
        seed(Collections.nCopies(10, future));
        List<String> writes = new ArrayList<>();
        SharedPreferences flaky = (SharedPreferences) Proxy.newProxyInstance(
                SharedPreferences.class.getClassLoader(), new Class<?>[] {SharedPreferences.class},
                (proxy, method, args) -> {
                    if (!method.getName().equals("edit")) return method.invoke(prefs, args);
                    SharedPreferences.Editor delegate = prefs.edit();
                    return Proxy.newProxyInstance(SharedPreferences.Editor.class.getClassLoader(),
                            new Class<?>[] {SharedPreferences.Editor.class}, (editor, call, values) -> {
                                if (call.getName().equals("putString") && "serious".equals(values[0])) {
                                    writes.add((String) values[1]);
                                }
                                if (call.getName().equals("commit") && writes.size() == 1) return false;
                                Object result = call.invoke(delegate, values);
                                return result == delegate ? editor : result;
                            });
                });
        ScreenSettings settings = new ScreenSettings(new ContextWrapper(isolated) {
            @Override
            public SharedPreferences getSharedPreferences(String key, int mode) {
                return flaky;
            }
        });

        assertFalse(settings.permit("serious"));
        assertEquals(Collections.nCopies(10, future), times());
        assertFalse(settings.permit("serious"));
        assertEquals("retry a failed correction while still at the limit", 2, writes.size());
        assertEquals(writes.get(0), writes.get(1));
        assertEquals(writes.get(0), prefs.getString("serious", ""));
        assertFalse(settings.permit("serious"));
        assertFalse(new ScreenSettings(isolated).permit("serious"));
        assertEquals(2, writes.size());
    }
}
