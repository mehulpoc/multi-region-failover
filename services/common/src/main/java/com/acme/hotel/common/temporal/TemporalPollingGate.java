package com.acme.hotel.common.temporal;

import java.util.concurrent.atomic.AtomicBoolean;
import java.util.function.Supplier;

/**
 * Warm-standby Temporal worker polling controller (PROMPT.md Section 1.5, 2.2, 4.1):
 *   - Workers stay connected to Temporal Cloud in us-west-2 with polling suspended (`suspendPolling`).
 *   - Polling SSM `/<org>/<app>/<env>/<region>/workers/temporal` (`on`|`off`) calls
 *     `resumePolling()` on failover and `suspendPolling()` on failback without container restart.
 */
public class TemporalPollingGate {

    public interface WorkerFactoryControl {
        void startConnected();
        void suspendPolling();
        void resumePolling();
    }

    private final String taskQueue;
    private final boolean isPrimary;
    private final Supplier<String> ssmFlagReader;
    private final WorkerFactoryControl workerControl;
    private final AtomicBoolean connected = new AtomicBoolean(false);
    private final AtomicBoolean pollingSuspended = new AtomicBoolean(true);

    public TemporalPollingGate(
            String taskQueue,
            boolean isPrimary,
            Supplier<String> ssmFlagReader,
            WorkerFactoryControl workerControl) {
        this.taskQueue = taskQueue;
        this.isPrimary = isPrimary;
        this.ssmFlagReader = ssmFlagReader;
        this.workerControl = workerControl;
    }

    /** Connects worker factory and applies initial polling state (`on` in primary, suspended in warm standby). */
    public synchronized void start() {
        if (!connected.getAndSet(true)) {
            workerControl.startConnected();
        }
        if (!isPrimary) {
            workerControl.suspendPolling();
            pollingSuspended.set(true);
        }
        reconcile();
    }

    /** Reconciles live worker polling state against SSM `workers/temporal` (`on` | `off`). */
    public synchronized boolean reconcile() {
        String raw = null;
        try {
            raw = ssmFlagReader.get();
        } catch (RuntimeException ignored) {
            // Preserve current state on transient SSM read failure.
            return !pollingSuspended.get();
        }

        boolean shouldPoll = (raw == null || raw.isBlank())
                ? isPrimary
                : "on".equalsIgnoreCase(raw.trim());

        if (shouldPoll && pollingSuspended.get()) {
            workerControl.resumePolling();
            pollingSuspended.set(false);
        } else if (!shouldPoll && !pollingSuspended.get()) {
            workerControl.suspendPolling();
            pollingSuspended.set(true);
        }
        return !pollingSuspended.get();
    }

    public boolean isConnected() {
        return connected.get();
    }

    public boolean isPollingSuspended() {
        return pollingSuspended.get();
    }

    public String getTaskQueue() {
        return taskQueue;
    }
}
