package com.acme.hotel.db;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

import java.sql.Connection;
import java.sql.SQLException;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicReference;
import org.junit.jupiter.api.Test;
import org.springframework.jdbc.datasource.DriverManagerDataSource;

class CommonDbTest {

    @Test
    void dynamicWriteDataSourceSwitchesBetweenProxyAndClusterWithoutRestart() throws Exception {
        DriverManagerDataSource proxyDs = new DriverManagerDataSource("jdbc:h2:mem:proxy_db;DB_CLOSE_DELAY=-1", "sa", "");
        DriverManagerDataSource clusterDs = new DriverManagerDataSource("jdbc:h2:mem:cluster_db;DB_CLOSE_DELAY=-1", "sa", "");
        AtomicReference<String> ssmValue = new AtomicReference<>("proxy");

        DynamicWriteDataSource routing = new DynamicWriteDataSource(proxyDs, clusterDs, ssmValue::get);
        assertThat(routing.getActivePath()).isEqualTo(DynamicWriteDataSource.WritePath.PROXY);
        try (Connection c1 = routing.getConnection()) {
            assertThat(c1.getMetaData().getURL()).contains("proxy_db");
        }

        // Simulate runbook flipping SSM db/write-path to cluster during failover.
        ssmValue.set("cluster");
        assertThat(routing.refreshWritePath()).isEqualTo(DynamicWriteDataSource.WritePath.CLUSTER);
        try (Connection c2 = routing.getConnection()) {
            assertThat(c2.getMetaData().getURL()).contains("cluster_db");
        }
    }

    @Test
    void failoverPoolEvictorEvictsAndRetriesOnReadOnlySqlState() {
        AtomicInteger evictions = new AtomicInteger();
        FailoverPoolEvictor evictor = new FailoverPoolEvictor(evictions::incrementAndGet);
        AtomicInteger attempts = new AtomicInteger();

        String result =
                evictor.executeWithFailoverRetry(
                        () -> {
                            if (attempts.incrementAndGet() == 1) {
                                throw new RuntimeException(
                                        "writer demoted", new SQLException("cannot execute INSERT in a read-only transaction", "25006"));
                            }
                            return "COMMITTED";
                        },
                        2);

        assertThat(result).isEqualTo("COMMITTED");
        assertThat(evictions.get()).isEqualTo(1);
        assertThat(evictor.getEvictionCount()).isEqualTo(1);
    }

    @Test
    void failoverPoolEvictorDoesNotEvictOnApplicationConstraintViolation() {
        AtomicInteger evictions = new AtomicInteger();
        FailoverPoolEvictor evictor = new FailoverPoolEvictor(evictions::incrementAndGet);

        assertThatThrownBy(
                        () ->
                                evictor.executeWithFailoverRetry(
                                        () -> {
                                            throw new RuntimeException(
                                                    "dup", new SQLException("duplicate key", "23505"));
                                        },
                                        3))
                .isInstanceOf(RuntimeException.class);
        assertThat(evictions.get()).isZero();
    }
}
