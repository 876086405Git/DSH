package io.github.ccch1mneyyy.dsh_app.phone;

import android.content.Context;
import android.content.ContextWrapper;
import android.content.SharedPreferences;
import android.test.AndroidTestCase;

import java.lang.reflect.Proxy;
import java.util.UUID;
import java.util.concurrent.atomic.AtomicInteger;

public class CompanionScreenMuteClockTest extends AndroidTestCase {
    private String name;
    private Context isolated;
    private SharedPreferences prefs;

    @Override
    protected void setUp() throws Exception {
        super.setUp();
        name = "screen-mute-test-" + UUID.randomUUID();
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

    public void testExplicitResumeRetiresAnExpiredMuteWithoutCancellingAnActiveCapture() {
        long expired = System.currentTimeMillis() - 3_600_000L;
        assertTrue(prefs.edit().putLong("muted_until_ms", expired).commit());
        ScreenSettings settings = new ScreenSettings(isolated);
        long generation = settings.getCaptureGeneration();
        settings.unmute();
        assertEquals("a clock correction must not bring back a dismissed deadline",
                0L, prefs.getLong("muted_until_ms", -1L));
        assertEquals(generation, settings.getCaptureGeneration());
        assertEquals(0L, ((Number) new ScreenSettings(isolated).snapshot().get("muted_until_ms")).longValue());
    }

    public void testAnActiveMuteEndsOnceAndAnAlreadyClearResumeLeavesCaptureAlone() {
        assertTrue(prefs.edit().putLong("muted_until_ms", System.currentTimeMillis() + 3_600_000L).commit());
        ScreenSettings settings = new ScreenSettings(isolated);
        long generation = settings.getCaptureGeneration();
        settings.unmute();
        assertEquals(0L, prefs.getLong("muted_until_ms", -1L));
        assertEquals(generation + 1, settings.getCaptureGeneration());
        settings.unmute();
        assertEquals(generation + 1, settings.getCaptureGeneration());
    }

    public void testAnotherExplicitResumeRetriesAFailedDeadlineClear() {
        long expired = System.currentTimeMillis() - 3_600_000L;
        assertTrue(prefs.edit().putLong("muted_until_ms", expired).commit());
        AtomicInteger clears = new AtomicInteger();
        SharedPreferences flaky = (SharedPreferences) Proxy.newProxyInstance(
                SharedPreferences.class.getClassLoader(), new Class<?>[] {SharedPreferences.class},
                (proxy, method, args) -> {
                    if (!method.getName().equals("edit")) return method.invoke(prefs, args);
                    SharedPreferences.Editor delegate = prefs.edit();
                    return Proxy.newProxyInstance(SharedPreferences.Editor.class.getClassLoader(),
                            new Class<?>[] {SharedPreferences.Editor.class}, (editor, call, values) -> {
                                if (call.getName().equals("commit") && clears.incrementAndGet() == 1) return false;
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

        long generation = settings.getCaptureGeneration();
        settings.unmute();
        assertEquals(expired, prefs.getLong("muted_until_ms", -1L));
        settings.unmute();
        assertEquals("the second explicit resume must clear the old on-disk mute",
                0L, prefs.getLong("muted_until_ms", -1L));
        settings.unmute();
        assertEquals(2, clears.get());
        assertEquals(generation, settings.getCaptureGeneration());
    }
}
