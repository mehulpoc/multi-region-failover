package com.acme.hotel.db;

import com.zaxxer.hikari.HikariDataSource;
import java.sql.SQLException;
import java.util.Set;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.function.Supplier;
import javax.sql.DataSource;

/**
 * Detects Aurora failover / read-only PostgreSQL SQLState errors and evicts stale pooled
 * connections so writes reconnect cleanly without restarting the ECS container (Section 4.1).
 */
public class FailoverPoolEvictor {

    private static final Set<String> FAILOVER_SQL_STATES =
            Set.of(
                    "25006", // read_only_sql_transaction (connected to demoted writer / reader)
                    "08001", // sqlclient_unable_to_establish_sqlconnection
                    "08003", // connection_does_not_exist
                    "08006", // connection_failure
                    "57P01", // admin_shutdown
                    "57P02", // crash_shutdown
                    "57P03"  // cannot_connect_now
            );

    private final Runnable evictAction;
    private final AtomicInteger evictionCount = new AtomicInteger();

    public FailoverPoolEvictor(DataSource dataSource) {
        this(() -> {
            if (dataSource instanceof HikariDataSource hikari && hikari.getHikariPoolMXBean() != null) {
                hikari.getHikariPoolMXBean().softEvictConnections();
            }
        });
    }

    public FailoverPoolEvictor(Runnable evictAction) {
        this.evictAction = evictAction;
    }

    public static boolean isFailoverSqlError(Throwable throwable) {
        Throwable cursor = throwable;
        while (cursor != null) {
            if (cursor instanceof SQLException sqlEx) {
                String state = sqlEx.getSQLState();
                if (state != null && FAILOVER_SQL_STATES.contains(state)) {
                    return true;
                }
            }
            String msg = cursor.getMessage();
            if (msg != null && msg.toLowerCase().contains("read-only transaction")) {
                return true;
            }
            cursor = cursor.getCause();
        }
        return false;
    }

    public <T> T executeWithFailoverRetry(Supplier<T> operation, int maxAttempts) {
        RuntimeException lastError = null;
        for (int attempt = 1; attempt <= Math.max(1, maxAttempts); attempt++) {
            try {
                return operation.get();
            } catch (RuntimeException ex) {
                lastError = ex;
                if (!isFailoverSqlError(ex) || attempt == maxAttempts) {
                    throw ex;
                }
                evictionCount.incrementAndGet();
                evictAction.run();
            }
        }
        throw lastError;
    }

    public int getEvictionCount() {
        return evictionCount.get();
    }
}
