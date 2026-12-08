#
# Docker helper
#

no_cache=true

# Build Docker image
build:
	docker build --pull --no-cache=$(no_cache) --progress=plain -t="obiba/opal:$(tag)" .

push:
	docker image push obiba/opal:$(tag)

java-version:
	docker run --rm --pull always eclipse-temurin:25-jre-resolute java -version

trivy:
	docker pull obiba/opal:latest
	@trivy image --severity HIGH,CRITICAL obiba/opal:latest > trivy-report.txt
