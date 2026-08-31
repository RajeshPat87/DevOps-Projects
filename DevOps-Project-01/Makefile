# DevOps Project 01 — 3-tier Java app on Floci
#
# Every target is safe to run on its own, and CI runs the same targets a human
# does: no step depends on an ID pasted from a previous step's console output.
#
#   make up            start the Floci emulator
#   make infra         terraform init + apply
#   make db            create the application schema
#   make build         compile the WAR (Maven in Docker)
#   make quality       SonarQube analysis (local)
#   make publish       deploy the WAR to the local Nexus
#   make deploy        run the application tier against the stack
#   make verify        smoke test the whole thing
#   make destroy       tear the stack down
#   make ci            build -> quality -> infra -> db -> deploy -> verify

SHELL          := /bin/bash
PROJECT_NAME   ?= javaapp
ENVIRONMENT    ?= dev
NAME_PREFIX    := $(PROJECT_NAME)-$(ENVIRONMENT)
DB_USER        ?= admin
DB_PASSWORD    ?= Admin123
KEY_NAME       ?= $(NAME_PREFIX)-key
INFRA_DIR      := infrastructure
APP_DIR        := Java-Login-App
MAVEN          := docker run --rm -v "$(PWD)/$(APP_DIR)":/app -v "$(HOME)/.m2":/root/.m2 \
                    --network host -w /app maven:3.9-eclipse-temurin-11 mvn
TF_VARS        := -var project_name=$(PROJECT_NAME) -var environment=$(ENVIRONMENT) \
                  -var db_username=$(DB_USER) -var db_password=$(DB_PASSWORD) -var key_name=$(KEY_NAME)

export PROJECT_NAME ENVIRONMENT DB_USER DB_PASSWORD

.PHONY: help up down-emulator env keypair infra-init infra-plan infra db build quality publish deploy verify outputs destroy clean ci ci-tools ci-tools-down

help:
	@grep -E '^[a-z][a-z-]*:.*?##' $(MAKEFILE_LIST) | sed 's/:.*##/\t/' | column -t -s "$$(printf '\t')"

up: ## Start the Floci AWS emulator and wait until it is ready
	floci aws start
	floci aws wait
	floci aws status

env: ## Print the environment variables that point the AWS CLI at Floci
	@floci aws env

keypair: ## Create the stack's key pair if it does not exist yet
	@source scripts/lib.sh; \
	  aws ec2 describe-key-pairs --key-names "$(KEY_NAME)" >/dev/null 2>&1 \
	  || aws ec2 create-key-pair --key-name "$(KEY_NAME)" --query KeyMaterial --output text > $(KEY_NAME).pem; \
	  chmod 600 $(KEY_NAME).pem 2>/dev/null || true; \
	  echo "key pair $(KEY_NAME) ready"

infra-init: ## terraform init
	terraform -chdir=$(INFRA_DIR) init -input=false

infra-plan: infra-init ## terraform plan
	terraform -chdir=$(INFRA_DIR) plan -input=false $(TF_VARS)

infra: infra-init keypair ## terraform apply
	terraform -chdir=$(INFRA_DIR) apply -auto-approve -input=false $(TF_VARS)

outputs: ## Show the stack outputs other steps consume
	terraform -chdir=$(INFRA_DIR) output

db: ## Create the application schema on the provisioned database
	./scripts/init-database.sh

build: ## Build the WAR
	$(MAVEN) clean package -DskipTests

test: ## Run the unit tests
	$(MAVEN) test

quality: ## Analyse the code with the local SonarQube
	$(MAVEN) sonar:sonar \
	  -Dsonar.host.url=$${SONAR_HOST_URL:-http://localhost:9000} \
	  -Dsonar.token=$${SONAR_TOKEN:?export SONAR_TOKEN from your local SonarQube}

publish: ## Publish the WAR to the local Nexus repository
	$(MAVEN) deploy -DskipTests -s /app/settings.xml

deploy: ## Run the application tier wired to the provisioned database
	./scripts/deploy-app.sh

verify: ## Smoke test the deployed stack
	./scripts/verify.sh

ci-tools: ## Start the local CI toolchain (SonarQube + Nexus)
	docker compose -f ci/docker-compose.ci.yml up -d
	@echo "SonarQube http://localhost:9000 (admin/admin)   Nexus http://localhost:8081"

ci-tools-down: ## Stop the local CI toolchain
	docker compose -f ci/docker-compose.ci.yml down

destroy: ## Tear down the stack
	-terraform -chdir=$(INFRA_DIR) apply -auto-approve -input=false $(TF_VARS) -var asg_desired_capacity=0 -var asg_min_size=0
	-aws autoscaling delete-auto-scaling-group --auto-scaling-group-name $(NAME_PREFIX)-asg --force-delete 2>/dev/null
	-terraform -chdir=$(INFRA_DIR) state rm module.asg.aws_autoscaling_group.main 2>/dev/null
	terraform -chdir=$(INFRA_DIR) destroy -auto-approve -input=false $(TF_VARS)
	-docker rm -f $(NAME_PREFIX)-app 2>/dev/null

clean: ## Remove build artifacts
	rm -rf $(APP_DIR)/target

ci: build test infra db deploy verify ## Everything CI runs, in order
