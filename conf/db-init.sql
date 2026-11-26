-- 日志分析记录表
CREATE TABLE IF NOT EXISTS report_runs (
    report_date DATE PRIMARY KEY,
    source_log TEXT NOT NULL,
    recorded_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

-- 日志统计指标表
CREATE TABLE IF NOT EXISTS report_metrics (
    report_date DATE NOT NULL,
    category TEXT NOT NULL,
    metric_key TEXT NOT NULL,
    metric_value BIGINT NOT NULL CHECK (metric_value >= 0),

    PRIMARY KEY (report_date, category, metric_key),

    FOREIGN KEY (report_date)
        REFERENCES report_runs (report_date)
        ON DELETE CASCADE
);