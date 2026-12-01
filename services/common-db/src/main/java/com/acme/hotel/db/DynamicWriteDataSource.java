package com.acme.hotel.db;

import java.util.Map;
import java.util.concurrent.atomic.AtomicReference;
import java.util.function.Supplier;
import javax.sql.DataSource;
import org.springframework.jdbc.datasource.lookup.AbstractRoutingDataSource;

/**
 * Dynamic write DataSource switching between RDS Proxy (`proxy`) and local Aurora cluster
 * endpoint (`cluster`) by polling SSM `/<org>/<app>/<env>/<region>/db/write-path` every 30s
 * without container restarts (Section 4.1).
 */
public class DynamicWriteDataSource extends AbstractRoutingDataSource {

    public enum WritePath {
        PROXY,
        CLUSTER;

        public static WritePath parse(String raw) {
            if (raw != null && "cluster".equalsIgnoreCase(raw.trim())) {
                return CLUSTER;
            }
            return PROXY;
        }
    }

    private final Supplier<String> writePathReader;
    private final AtomicReference<WritePath> activePath = new AtomicReference<>(WritePath.PROXY);

    public DynamicWriteDataSource(
            DataSource proxyDataSource, DataSource clusterDataSource, Supplier<String> writePathReader) {
        this.writePathReader = writePathReader;
        setTargetDataSources(
                Map.of(WritePath.PROXY, proxyDataSource, WritePath.CLUSTER, clusterDataSource));
        setDefaultTargetDataSource(proxyDataSource);
        afterPropertiesSet();
    }

    public WritePath refreshWritePath() {
        try {
            WritePath next = WritePath.parse(writePathReader.get());
            activePath.set(next);
            return next;
        } catch (RuntimeException ignored) {
            return activePath.get();
        }
    }

    public WritePath getActivePath() {
        return activePath.get();
    }

    @Override
    protected Object determineCurrentLookupKey() {
        return activePath.get();
    }
}
