"""Glue 5.0 Curated ETL Job: rolling 3-day MERGE INTO `booking_daily` (Section 1.6 & 4.4).

Recomputes the last `ROLLING_DAYS` (default 3) UTC days from Iceberg v2 `booking_events`
and merges into `booking_daily` keyed on `(day, hotel_id)`. Re-running after failover or
weekly catch-up is 100% idempotent with zero duplicate aggregates.
"""

from __future__ import annotations

import datetime as dt
import sys


def build_create_booking_daily_ddl(database: str, warehouse: str) -> str:
    return f"""
    CREATE TABLE IF NOT EXISTS glue_catalog.{database}.booking_daily (
        day DATE,
        hotel_id STRING,
        booking_count BIGINT,
        gross_revenue_cents BIGINT,
        updated_at TIMESTAMP
    )
    USING iceberg
    PARTITIONED BY (day)
    TBLPROPERTIES (
        'format-version' = '2',
        'location' = '{warehouse.rstrip("/")}/booking_daily'
    )
    """


def build_rolling_merge_sql(
    database: str,
    as_of_date: dt.date,
    rolling_days: int = 3,
) -> str:
    """Build Spark SQL Iceberg `MERGE INTO booking_daily ON (day, hotel_id)` for rolling window."""
    window_start = (as_of_date - dt.timedelta(days=rolling_days - 1)).isoformat()
    window_end = as_of_date.isoformat()
    return f"""
    MERGE INTO glue_catalog.{database}.booking_daily AS target
    USING (
        SELECT
            CAST(event_day AS DATE) AS day,
            hotel_id,
            COUNT(DISTINCT event_id) AS booking_count,
            SUM(total_cents) AS gross_revenue_cents,
            CURRENT_TIMESTAMP() AS updated_at
        FROM glue_catalog.{database}.booking_events
        WHERE event_type = 'BookingConfirmed'
          AND CAST(event_day AS DATE) BETWEEN DATE '{window_start}' AND DATE '{window_end}'
        GROUP BY CAST(event_day AS DATE), hotel_id
    ) AS src
    ON target.day = src.day AND target.hotel_id = src.hotel_id
    WHEN MATCHED THEN UPDATE SET
        target.booking_count = src.booking_count,
        target.gross_revenue_cents = src.gross_revenue_cents,
        target.updated_at = src.updated_at
    WHEN NOT MATCHED THEN INSERT (day, hotel_id, booking_count, gross_revenue_cents, updated_at)
    VALUES (src.day, src.hotel_id, src.booking_count, src.gross_revenue_cents, src.updated_at)
    """


def build_duckdb_rolling_upsert_sql(as_of_date: dt.date, rolling_days: int = 3) -> str:
    """Equivalent DuckDB SQL for local CI testing without a Spark cluster."""
    window_start = (as_of_date - dt.timedelta(days=rolling_days - 1)).isoformat()
    window_end = as_of_date.isoformat()
    return f"""
    INSERT INTO booking_daily (day, hotel_id, booking_count, gross_revenue_cents)
    SELECT
        event_day AS day,
        hotel_id,
        COUNT(DISTINCT event_id) AS booking_count,
        SUM(total_cents) AS gross_revenue_cents
    FROM booking_events
    WHERE event_type = 'BookingConfirmed'
      AND event_day BETWEEN '{window_start}' AND '{window_end}'
    GROUP BY event_day, hotel_id
    ON CONFLICT (day, hotel_id) DO UPDATE SET
        booking_count = EXCLUDED.booking_count,
        gross_revenue_cents = EXCLUDED.gross_revenue_cents;
    """


def run_glue_job() -> None:  # pragma: no cover - executes inside AWS Glue 5.0 runtime
    from awsglue.utils import getResolvedOptions
    from pyspark.sql import SparkSession

    args = getResolvedOptions(sys.argv, ["GLUE_DATABASE", "WAREHOUSE_PATH", "ROLLING_DAYS"])
    db = args["GLUE_DATABASE"]
    warehouse = args["WAREHOUSE_PATH"]
    rolling_days = int(args.get("ROLLING_DAYS", "3"))

    spark = (
        SparkSession.builder.appName("booking-daily-curated-etl")
        .config("spark.sql.catalog.glue_catalog", "org.apache.iceberg.spark.SparkCatalog")
        .config("spark.sql.catalog.glue_catalog.catalog-impl", "org.apache.iceberg.aws.glue.GlueCatalog")
        .config("spark.sql.catalog.glue_catalog.io-impl", "org.apache.iceberg.aws.s3.S3FileIO")
        .config("spark.sql.catalog.glue_catalog.warehouse", warehouse)
        .getOrCreate()
    )
    spark.sql(build_create_booking_daily_ddl(db, warehouse))
    spark.sql(build_rolling_merge_sql(db, dt.datetime.now(dt.timezone.utc).date(), rolling_days))


if __name__ == "__main__":  # pragma: no cover
    run_glue_job()
