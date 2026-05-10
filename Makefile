.PHONY: up down create destroy logs health simulate clean

PLATFORM=./platform
ENV ?=
MODE ?=

up: ## Start Nginx + cleanup daemon + API
	@echo "▶ Starting Nginx..."
	@docker start sandbox-nginx 2>/dev/null || \
	  docker run -d --name sandbox-nginx --network sandbox-nginx-net \
	    -p 80:80 \
	    -v $(PWD)/nginx/nginx.conf:/etc/nginx/nginx.conf:ro \
	    -v $(PWD)/nginx/conf.d:/etc/nginx/conf.d \
	    nginx:alpine
	@echo "▶ Starting cleanup daemon..."
	@nohup $(PLATFORM)/cleanup_daemon.sh > logs/cleanup.log 2>&1 &
	@echo "▶ Starting health poller..."
	@nohup ./monitor/poller.sh > logs/poller.log 2>&1 &
	@echo "▶ Starting API on :8000..."
	@nohup python3 $(PLATFORM)/api.py > logs/api.log 2>&1 & \
	  echo $$! > logs/api.pid
	@echo "✅ All services up"

down: ## Stop everything and destroy all envs
	@echo "▶ Destroying all environments..."
	@for f in envs/*.json; do \
	  ENV_ID=$$(jq -r '.id' "$$f" 2>/dev/null); \
	  [ -n "$$ENV_ID" ] && $(PLATFORM)/destroy_env.sh "$$ENV_ID" || true; \
	done
	@echo "▶ Stopping Nginx..."
	@docker stop sandbox-nginx 2>/dev/null || true
	@echo "▶ Stopping API..."
	@[ -f logs/api.pid ] && kill $$(cat logs/api.pid) 2>/dev/null || true
	@pkill -f cleanup_daemon.sh 2>/dev/null || true
	@pkill -f poller.sh 2>/dev/null || true
	@echo "✅ All down"

create: ## Create a new environment (interactive)
	@read -p "Environment name: " name; \
	read -p "TTL in seconds [1800]: " ttl; \
	ttl=$${ttl:-1800}; \
	$(PLATFORM)/create_env.sh "$$name" "$$ttl"

destroy: ## Destroy specific env (make destroy ENV=env-abc123)
	@[ -z "$(ENV)" ] && echo "Usage: make destroy ENV=<env_id>" && exit 1 || true
	@$(PLATFORM)/destroy_env.sh $(ENV)

logs: ## Tail logs for an env (make logs ENV=env-abc123)
	@[ -z "$(ENV)" ] && echo "Usage: make logs ENV=<env_id>" && exit 1 || true
	@tail -f logs/$(ENV)/app.log 2>/dev/null || \
	  tail -f logs/archived/$(ENV)/app.log 2>/dev/null || \
	  echo "No logs found for $(ENV)"

health: ## Show health status of all envs
	@echo "=== Environment Health Status ==="
	@for f in envs/*.json; do \
	  [ -f "$$f" ] || continue; \
	  ID=$$(jq -r '.id' "$$f"); \
	  STATUS=$$(jq -r '.status' "$$f"); \
	  PORT=$$(jq -r '.port' "$$f"); \
	  echo "  $$ID (port $$PORT): $$STATUS"; \
	  tail -3 logs/$$ID/health.log 2>/dev/null | sed 's/^/    /'; \
	done

simulate: ## Simulate outage (make simulate ENV=env-abc123 MODE=crash)
	@[ -z "$(ENV)" ] && echo "Usage: make simulate ENV=<env_id> MODE=<mode>" && exit 1 || true
	@[ -z "$(MODE)" ] && echo "Usage: make simulate ENV=<env_id> MODE=<mode>" && exit 1 || true
	@$(PLATFORM)/simulate_outage.sh --env $(ENV) --mode $(MODE)

clean: ## Wipe all state, logs, archives
	@echo "▶ Cleaning all state and logs..."
	@rm -rf logs/* envs/* nginx/conf.d/*.conf
	@mkdir -p logs/archived
	@echo "✅ Clean"

start-api: ## Start API in foreground (for dev)
	@cd platform && uvicorn api:app --host 0.0.0.0 --port 8000 --reload

help: ## Show this help
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) | \
	  awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-15s\033[0m %s\n", $$1, $$2}'
