docker network create pg-lab

docker run -d --name pg18 \
    --network pg-lab \
    -e POSTGRES_PASSWORD={YOUR-PSWD} \
    -v pg18-data:/var/lib/postgresql \
    -p 5433:5432 \
    postgres:18


Save env details in .env file 

(

    DB_USERNAME={YOUR-USERNAME}

    DB_PASSWORD={YOUR-PSWD}

    DB_HOST=localhost

    DB_PORT=5433

    DB_NAME=nyc_taxi
    
)


alembic upgrade head

alembic downgrade -1

docker exec -u postgres pg18 psql -c "CREATE DATABASE nyc_taxi"

docker exec -u postgres pg18 psql -d nyc_taxi -c "CREATE EXTENSION IF NOT EXISTS pg_walinspect"

docker exec -u postgres pg18 psql -d nyc_taxi -c "ALTER SYSTEM SET shared_preload_libraries=pg_stat_statements"

docker exec -u postgres pg18 psql -d nyc_taxi -c "CREATE EXTENSION IF NOT EXISTS pg_stat_statements"

docker exec -u postgres pg18 psql -d nyc_taxi -c "ALTER SYSTEM SET track_io_timing = on;"

docker exec -u postgres pg18 psql -d nyc_taxi -c "ALTER SYSTEM SET track_wal_io_timing = on;"

docker restart pg18

SHOW data_directory;      -- /var/lib/postgresql/18/docker

Run COPY 100k rows to nyc_taxi (modify IN-01 understand.py for method5)