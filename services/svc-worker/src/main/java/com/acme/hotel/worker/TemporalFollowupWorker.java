package com.acme.hotel.worker;

import com.acme.hotel.common.model.HotelDtos.BookingEvent;
import com.acme.hotel.common.temporal.TemporalPollingGate;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import java.util.function.Consumer;

/**
 * Temporal follow-up workflow worker (`mr-followups`, PROMPT.md Section 4.1 & Milestone 5).
 * Stays connected in warm standby with polling suspended via `TemporalPollingGate` until
 * failover flips SSM `workers/temporal = on`. Executes idempotent follow-up `followup-<bookingId>`.
 */
public class TemporalFollowupWorker {

    public static final String TASK_QUEUE = "mr-followups";

    private final TemporalPollingGate pollingGate;
    private final Set<String> completedFollowups = ConcurrentHashMap.newKeySet();

    public TemporalFollowupWorker(TemporalPollingGate pollingGate) {
        this.pollingGate = pollingGate;
    }

    public static String workflowIdFor(String bookingId) {
        return "followup-" + bookingId;
    }

    /**
     * Dispatches a follow-up workflow only when polling is active (not suspended in warm standby),
     * deduplicating by deterministic workflow ID `followup-<bookingId>`.
     */
    public boolean handleFollowupTask(BookingEvent event, Consumer<String> sideEffect) {
        if (!pollingGate.isConnected() || pollingGate.isPollingSuspended()) {
            return false;
        }
        String wfId = workflowIdFor(event.bookingId());
        if (!completedFollowups.add(wfId)) {
            return false;
        }
        sideEffect.accept(wfId);
        return true;
    }

    public TemporalPollingGate getPollingGate() {
        return pollingGate;
    }

    public int completedCount() {
        return completedFollowups.size();
    }
}
