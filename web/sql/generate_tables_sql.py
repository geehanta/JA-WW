"""Regenerates sql/01_create_tables.sql from the models (SQL Server dialect).
Run from the web folder:  python3 sql/generate_tables_sql.py"""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
from sqlalchemy.dialects import mssql
from sqlalchemy.schema import CreateIndex, CreateTable

from jaww_core.models import Base

out = ["-- JA-WW master database tables (SQL Server 2022).",
       "-- GENERATED from jaww_core/models.py by sql/generate_tables_sql.py – do not edit by hand.",
       "-- Run once, connected to the JA_WW database, by someone allowed to create tables.",
       "-- Safe to re-run: each table is only created if it doesn't exist.",
       "", "USE JA_WW;", "GO", ""]
# SQL Server 2012+ (incl. 2022): use NVARCHAR(max)/VARCHAR(max), not NTEXT/TEXT.
dialect = mssql.dialect(deprecate_large_types=True)
for table in Base.metadata.sorted_tables:
    ddl = str(CreateTable(table).compile(dialect=dialect)).strip()
    out.append(f"IF OBJECT_ID(N'dbo.{table.name}', N'U') IS NULL\nBEGIN\n{ddl};")
    for idx in sorted(table.indexes, key=lambda i: i.name):
        out.append(str(CreateIndex(idx).compile(dialect=dialect)).strip() + ";")
    out.append("END\nGO\n")
Path(__file__).with_name("01_create_tables.sql").write_text("\n".join(out), encoding="utf-8")
print("wrote sql/01_create_tables.sql")
