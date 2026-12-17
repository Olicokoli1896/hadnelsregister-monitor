# Alternative zu systemd: der Monitor im Container.
# Das Repository wird als Volume nach /repo eingebunden (siehe docker-compose.yml),
# damit Datenstand und Git-Historie außerhalb des Containers erhalten bleiben.
FROM python:3.12-slim
RUN apt-get update \
 && apt-get install -y --no-install-recommends git openssh-client tzdata util-linux \
 && rm -rf /var/lib/apt/lists/*
COPY requirements.txt /tmp/requirements.txt
RUN pip install --no-cache-dir -r /tmp/requirements.txt
ENV TZ=Europe/Berlin HR_NO_VENV=1 HR_PYTHON=python
RUN git config --system --add safe.directory /repo
WORKDIR /repo
ENTRYPOINT ["/repo/deploy/run.sh"]
