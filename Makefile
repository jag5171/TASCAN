PYTHON ?= python3
RUN = docker compose run --rm runner

.PHONY: smoke-data build up-core up-cassandra up-all down download load-pg load-mongo load-cassandra equivalence acid cap perf-pg perf-mongo perf-cassandra summarize test clean-results

smoke-data:
	$(RUN) python scripts/create_smoke_data.py

build:
	docker compose build runner

up-core:
	docker compose up -d postgres mongo1 mongo2 mongo3 mongo-init

up-cassandra:
	docker compose up -d cassandra1 cassandra2 cassandra3

up-all: up-core up-cassandra


down:
	docker compose down

# Download can run on the host after: pip install kagglehub
# or inside the reproducible runner image.
download:
	$(RUN) python scripts/download_olist.py

load-pg:
	$(RUN) python scripts/load_olist.py --target postgres

load-mongo:
	$(RUN) python scripts/load_olist.py --target mongo

load-cassandra:
	$(RUN) python scripts/load_olist.py --target cassandra


equivalence:
	$(RUN) python -m src.tascan.benchmarks.query_equivalence --queries config/queries.yaml

acid:
	$(RUN) python -m src.tascan.benchmarks.acid_harness --backend both --rounds 30

cap:
	bash scripts/run_cap_experiment.sh

perf-pg:
	$(RUN) python -m src.tascan.benchmarks.performance --backend postgres --clients 1 5 10 25 --operations 500

perf-mongo:
	$(RUN) python -m src.tascan.benchmarks.performance --backend mongo --clients 1 5 10 25 --operations 500

perf-cassandra:
	$(RUN) python -m src.tascan.benchmarks.performance --backend cassandra --clients 1 5 10 25 --operations 500

summarize:
	$(RUN) python -m src.tascan.benchmarks.summarize

test:
	$(RUN) pytest -q

clean-results:
	rm -f results/*.csv results/*.json results/*.log
