"""Local DuckDB (with stdlib sqlite3 fallback) unit tests for glue/booking-daily ETL (Section 4.4)."""

from __future__ import annotations

import datetime as dt
import sqlite3
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import booking_daily  # noqa: E402

try:
    import duckdb  # type: ignore[import-not-found]
except ImportError:
    duckdb = None


class TestBookingDailyEtl(unittest.TestCase):
    def test_spark_sql_contains_rolling_3_day_merge_into(self) -> None:
        sql = booking_daily.build_rolling_merge_sql("acme_lake", dt.date(2026, 11, 30), rolling_days=3)
        self.assertIn("MERGE INTO glue_catalog.acme_lake.booking_daily", sql)
        self.assertIn("ON target.day = src.day AND target.hotel_id = src.hotel_id", sql)
        self.assertIn("DATE '2026-11-28' AND DATE '2026-11-30'", sql)

    def test_rolling_3_day_upsert_matches_booking_events_idempotently(self) -> None:
        as_of = dt.date(2026, 11, 30)
        upsert_sql = booking_daily.build_duckdb_rolling_upsert_sql(as_of, rolling_days=3)

        rows = [
            # Outside 3-day rolling window (2026-11-26) -> should not be touched by window
            ("evt-old", "BookingConfirmed", "hotel-1", 10000, "2026-11-26"),
            # Inside 3-day window (2026-11-28..2026-11-30)
            ("evt-1", "BookingConfirmed", "hotel-1", 40000, "2026-11-28"),
            ("evt-2", "BookingConfirmed", "hotel-1", 25000, "2026-11-28"),
            ("evt-3", "BookingConfirmed", "hotel-2", 30000, "2026-11-29"),
            ("evt-4", "BookingCancelled", "hotel-2", 30000, "2026-11-29"),
            ("evt-5", "BookingConfirmed", "hotel-1", 50000, "2026-11-30"),
        ]

        if duckdb is not None:
            conn = duckdb.connect(":memory:")
        else:
            conn = sqlite3.connect(":memory:")

        conn.execute(
            """
            CREATE TABLE booking_events (
                event_id VARCHAR,
                event_type VARCHAR,
                hotel_id VARCHAR,
                total_cents BIGINT,
                event_day VARCHAR
            )
            """
        )
        conn.execute(
            """
            CREATE TABLE booking_daily (
                day VARCHAR,
                hotel_id VARCHAR,
                booking_count BIGINT,
                gross_revenue_cents BIGINT,
                PRIMARY KEY (day, hotel_id)
            )
            """
        )
        conn.executemany("INSERT INTO booking_events VALUES (?, ?, ?, ?, ?)", rows)

        # Run twice (simulating failover re-run) -> must produce identical, duplicate-free aggregates.
        conn.execute(upsert_sql)
        conn.execute(upsert_sql)

        # Late-arriving event inside 3-day window -> re-running MERGE updates aggregate cleanly.
        conn.execute(
            "INSERT INTO booking_events VALUES (?, ?, ?, ?, ?)",
            ("evt-6", "BookingConfirmed", "hotel-2", 20000, "2026-11-29"),
        )
        conn.execute(upsert_sql)

        result = conn.execute(
            "SELECT day, hotel_id, booking_count, gross_revenue_cents FROM booking_daily ORDER BY day, hotel_id"
        ).fetchall()
        self.assertEqual(
            result,
            [
                ("2026-11-28", "hotel-1", 2, 65000),
                ("2026-11-29", "hotel-2", 2, 50000),
                ("2026-11-30", "hotel-1", 1, 50000),
            ],
        )


if __name__ == "__main__":
    unittest.main()
