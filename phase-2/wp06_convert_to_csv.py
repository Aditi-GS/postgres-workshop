import pyarrow.parquet as pq
import pyarrow.csv as pacsv
from pathlib import Path

DATA_DIR = Path(__file__).resolve().parent.parent / "data"
SRC = DATA_DIR / "yellow_tripdata_2025.parquet"
DST = r"yellow_trips.csv"
LIMIT = 4_300_000

pf = pq.ParquetFile(SRC)
written = 0
opts = pacsv.WriteOptions(include_header=False)
with pacsv.CSVWriter(DST, pf.schema_arrow, write_options=opts) as w:
    for batch in pf.iter_batches(batch_size=100_000):
        if written + batch.num_rows > LIMIT:
            batch = batch.slice(0, LIMIT - written)
        w.write(batch)
        written += batch.num_rows
        if written >= LIMIT:
            break
print("rows written:", written)