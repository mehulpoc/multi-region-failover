package com.acme.hotel.lake;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertTrue;

import com.acme.hotel.lake.BookingLakePipeline.BookingEventRow;
import com.acme.hotel.lake.BookingLakePipeline.IcebergUpsertSink;
import com.acme.hotel.lake.BookingLakePipeline.LakeConfig;
import java.time.Instant;
import java.util.List;
import org.junit.jupiter.api.Test;

class BookingLakePipelineTest {

    @Test
    void usesRegionSpecificConsumerGroupAndIcebergV2UpsertDdl() {
        LakeConfig east = LakeConfig.forRegion("us-east-1", "b1:9098", "db_use1", "s3://east/wh");
        LakeConfig west = LakeConfig.forRegion("us-west-2", "b2:9098", "db_usw2", "s3://west/wh");

        assertEquals("flink-lake-us-east-1", east.kafkaGroupId());
        assertEquals("flink-lake-us-west-2", west.kafkaGroupId());

        String ddl = BookingLakePipeline.icebergTableDdl(west);
        assertTrue(ddl.contains("'format-version' = '2'"));
        assertTrue(ddl.contains("'write.upsert.enabled' = 'true'"));
        assertTrue(ddl.contains("PRIMARY KEY (event_id) NOT ENFORCED"));
    }

    @Test
    void icebergUpsertByEventIdProducesZeroDuplicatesOnFailoverReplay() throws Exception {
        IcebergUpsertSink sink = new IcebergUpsertSink();
        BookingEventRow e1 = new BookingEventRow(
                "evt-1", "BookingConfirmed", "bk-1", "hotel-1", 49280L, "USD",
                "us-east-1", Instant.parse("2026-11-30T10:00:00Z"));
        BookingEventRow e2 = new BookingEventRow(
                "evt-2", "BookingConfirmed", "bk-2", "hotel-2", 35000L, "USD",
                "us-west-2", Instant.parse("2026-11-30T10:05:00Z"));

        // Initial ingest + full replay after standby Flink starts without snapshot
        sink.upsertAll(List.of(e1, e2, e1, e2));
        assertEquals(2, sink.size());

        // JSON deserialization round-trip
        String raw = """
                {"eventId":"evt-3","eventType":"BookingConfirmed","bookingId":"bk-3",
                 "hotelId":"hotel-1","totalCents":22000,"currency":"USD",
                 "region":"us-west-2","occurredAt":"2026-11-30T10:10:00Z"}
                """;
        BookingEventRow parsed = BookingLakePipeline.parseJson(raw);
        sink.upsert(parsed);
        sink.upsert(parsed);
        assertEquals(3, sink.size());
    }
}
