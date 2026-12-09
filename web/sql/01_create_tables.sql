-- JA-WW master database tables (SQL Server 2022).
-- GENERATED from jaww_core/models.py by sql/generate_tables_sql.py – do not edit by hand.
-- Run once, connected to the JA_WW database, by someone allowed to create tables.
-- Safe to re-run: each table is only created if it doesn't exist.

USE JA_WW;
GO

IF OBJECT_ID(N'dbo.audit_log', N'U') IS NULL
BEGIN
CREATE TABLE audit_log (
	id INTEGER NOT NULL IDENTITY, 
	at DATETIME NOT NULL, 
	actor VARCHAR(64) NOT NULL, 
	action VARCHAR(60) NOT NULL, 
	target NVARCHAR(200) NULL, 
	detail NVARCHAR(max) NULL, 
	PRIMARY KEY (id)
);
CREATE INDEX ix_audit_log_at ON audit_log (at);
END
GO

IF OBJECT_ID(N'dbo.bundles', N'U') IS NULL
BEGIN
CREATE TABLE bundles (
	seq INTEGER NOT NULL, 
	file_name VARCHAR(80) NOT NULL, 
	created_at DATETIME NOT NULL, 
	created_by VARCHAR(64) NULL, 
	record_count INTEGER NOT NULL, 
	photo_count INTEGER NOT NULL, 
	size_bytes INTEGER NOT NULL, 
	sha256 VARCHAR(64) NULL, 
	last_batch_id INTEGER NOT NULL, 
	status VARCHAR(16) NOT NULL, 
	downloaded_at DATETIME NULL, 
	imported_at DATETIME NULL, 
	detail NVARCHAR(max) NULL, 
	PRIMARY KEY (seq)
);
END
GO

IF OBJECT_ID(N'dbo.categories', N'U') IS NULL
BEGIN
CREATE TABLE categories (
	id VARCHAR(64) NOT NULL, 
	name NVARCHAR(120) NOT NULL, 
	template VARCHAR(32) NOT NULL, 
	icon_key VARCHAR(32) NOT NULL, 
	active BIT NOT NULL DEFAULT 1, 
	built_in BIT NOT NULL, 
	created_at DATETIME NOT NULL, 
	updated_at DATETIME NOT NULL, 
	PRIMARY KEY (id)
);
END
GO

IF OBJECT_ID(N'dbo.devices', N'U') IS NULL
BEGIN
CREATE TABLE devices (
	id VARCHAR(64) NOT NULL, 
	label NVARCHAR(120) NULL, 
	last_user VARCHAR(64) NULL, 
	last_ip VARCHAR(45) NULL, 
	first_seen_at DATETIME NOT NULL, 
	last_seen_at DATETIME NOT NULL, 
	PRIMARY KEY (id)
);
END
GO

IF OBJECT_ID(N'dbo.sync_batches', N'U') IS NULL
BEGIN
CREATE TABLE sync_batches (
	id INTEGER NOT NULL IDENTITY, 
	hub_batch_id INTEGER NULL, 
	received_at DATETIME NOT NULL, 
	username VARCHAR(64) NOT NULL, 
	device_id VARCHAR(64) NULL, 
	client_ip VARCHAR(45) NULL, 
	record_count INTEGER NOT NULL, 
	accepted INTEGER NOT NULL, 
	rejected INTEGER NOT NULL, 
	error NVARCHAR(max) NULL, 
	PRIMARY KEY (id)
);
CREATE INDEX ix_sync_batches_hub_batch_id ON sync_batches (hub_batch_id);
CREATE INDEX ix_sync_batches_received_at ON sync_batches (received_at);
END
GO

IF OBJECT_ID(N'dbo.users', N'U') IS NULL
BEGIN
CREATE TABLE users (
	id INTEGER NOT NULL IDENTITY, 
	username VARCHAR(64) NOT NULL, 
	full_name NVARCHAR(120) NOT NULL, 
	role VARCHAR(20) NOT NULL, 
	password_hash VARCHAR(100) NOT NULL, 
	active BIT NOT NULL, 
	created_at DATETIME NOT NULL, 
	updated_at DATETIME NOT NULL, 
	last_login_at DATETIME NULL, 
	PRIMARY KEY (id)
);
CREATE UNIQUE INDEX ix_users_username ON users (username);
END
GO

IF OBJECT_ID(N'dbo.records', N'U') IS NULL
BEGIN
CREATE TABLE records (
	id VARCHAR(36) NOT NULL, 
	category_id VARCHAR(64) NOT NULL, 
	title NVARCHAR(200) NOT NULL, 
	collected_by VARCHAR(64) NOT NULL, 
	device_id VARCHAR(64) NULL, 
	project_id NVARCHAR(120) NULL, 
	project_code NVARCHAR(60) NULL, 
	latitude FLOAT NULL, 
	longitude FLOAT NULL, 
	gps_accuracy_m FLOAT NULL, 
	start_time VARCHAR(5) NULL, 
	end_time VARCHAR(5) NULL, 
	completion INTEGER NOT NULL, 
	notes NVARCHAR(max) NULL, 
	created_at DATETIME NOT NULL, 
	updated_at DATETIME NOT NULL, 
	first_received_at DATETIME NOT NULL, 
	last_received_at DATETIME NOT NULL, 
	sync_count INTEGER NOT NULL, 
	data_json NVARCHAR(max) NOT NULL, 
	exported_at DATETIME NULL, 
	bundle_seq INTEGER NULL, 
	master_at DATETIME NULL, 
	PRIMARY KEY (id), 
	FOREIGN KEY(category_id) REFERENCES categories (id)
);
CREATE INDEX ix_records_category_id ON records (category_id);
CREATE INDEX ix_records_collected_by ON records (collected_by);
CREATE INDEX ix_records_created_at ON records (created_at);
CREATE INDEX ix_records_project_id ON records (project_id);
END
GO

IF OBJECT_ID(N'dbo.sync_inbox', N'U') IS NULL
BEGIN
CREATE TABLE sync_inbox (
	id INTEGER NOT NULL IDENTITY, 
	batch_id INTEGER NOT NULL, 
	record_id VARCHAR(36) NOT NULL, 
	payload NVARCHAR(max) NOT NULL, 
	status VARCHAR(16) NOT NULL, 
	error NVARCHAR(max) NULL, 
	received_at DATETIME NOT NULL, 
	processed_at DATETIME NULL, 
	PRIMARY KEY (id), 
	FOREIGN KEY(batch_id) REFERENCES sync_batches (id)
);
CREATE INDEX ix_sync_inbox_batch_id ON sync_inbox (batch_id);
CREATE INDEX ix_sync_inbox_record_id ON sync_inbox (record_id);
END
GO

IF OBJECT_ID(N'dbo.barcodes', N'U') IS NULL
BEGIN
CREATE TABLE barcodes (
	id INTEGER NOT NULL IDENTITY, 
	record_id VARCHAR(36) NOT NULL, 
	code NVARCHAR(120) NOT NULL, 
	PRIMARY KEY (id), 
	FOREIGN KEY(record_id) REFERENCES records (id)
);
CREATE INDEX ix_barcodes_code ON barcodes (code);
CREATE INDEX ix_barcodes_record_id ON barcodes (record_id);
END
GO

IF OBJECT_ID(N'dbo.feces_samples', N'U') IS NULL
BEGIN
CREATE TABLE feces_samples (
	record_id VARCHAR(36) NOT NULL, 
	species NVARCHAR(60) NULL, 
	bags_collected INTEGER NULL, 
	air_temp_c FLOAT NULL, 
	humidity_pct FLOAT NULL, 
	weather VARCHAR(32) NULL, 
	rain_24h_mm FLOAT NULL, 
	PRIMARY KEY (record_id), 
	FOREIGN KEY(record_id) REFERENCES records (id)
);
END
GO

IF OBJECT_ID(N'dbo.media', N'U') IS NULL
BEGIN
CREATE TABLE media (
	id INTEGER NOT NULL IDENTITY, 
	record_id VARCHAR(36) NOT NULL, 
	field_key VARCHAR(64) NOT NULL, 
	file_name NVARCHAR(200) NOT NULL, 
	stored_path NVARCHAR(400) NULL, 
	size_bytes INTEGER NULL, 
	sha256 VARCHAR(64) NULL, 
	received BIT NOT NULL, 
	received_at DATETIME NULL, 
	PRIMARY KEY (id), 
	FOREIGN KEY(record_id) REFERENCES records (id)
);
CREATE INDEX ix_media_record_id ON media (record_id);
END
GO

IF OBJECT_ID(N'dbo.wastewater_samples', N'U') IS NULL
BEGIN
CREATE TABLE wastewater_samples (
	record_id VARCHAR(36) NOT NULL, 
	location NVARCHAR(40) NULL, 
	precipitation_24h VARCHAR(8) NULL, 
	contamination NVARCHAR(200) NULL, 
	permanence VARCHAR(32) NULL, 
	surroundings NVARCHAR(200) NULL, 
	water_color VARCHAR(32) NULL, 
	water_coloration VARCHAR(32) NULL, 
	water_clarity VARCHAR(32) NULL, 
	water_odor NVARCHAR(200) NULL, 
	observed_flow VARCHAR(32) NULL, 
	depth_cm FLOAT NULL, 
	water_temp_c FLOAT NULL, 
	water_ph FLOAT NULL, 
	air_temp_c FLOAT NULL, 
	humidity_pct FLOAT NULL, 
	wind_force_bft INTEGER NULL, 
	wind_direction VARCHAR(4) NULL, 
	weather VARCHAR(32) NULL, 
	rain_24h_mm FLOAT NULL, 
	PRIMARY KEY (record_id), 
	FOREIGN KEY(record_id) REFERENCES records (id)
);
END
GO
