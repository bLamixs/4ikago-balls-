ARG PYTHON_BASE=python:3.12.16-slim-bookworm
FROM ${PYTHON_BASE} AS build
WORKDIR /app

COPY backend/requirements.txt backend/requirements.txt
COPY requirements-docker.txt .
RUN python -m venv /opt/venv \
    && /opt/venv/bin/pip install --no-cache-dir -r requirements-docker.txt

FROM ${PYTHON_BASE}
ENV PATH="/opt/venv/bin:$PATH" PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1
WORKDIR /app

RUN groupadd --system app && useradd --system --gid app --no-create-home app
COPY --from=build /opt/venv /opt/venv
COPY backend/app.py backend/app.py
COPY frontend/ frontend/
USER app
EXPOSE 8000
HEALTHCHECK --interval=5s --timeout=3s --start-period=5s --retries=6 \
    CMD ["python", "-c", "from urllib.request import urlopen; urlopen('http://127.0.0.1:8000/health', timeout=2).close()"]
CMD ["gunicorn", "--bind", "0.0.0.0:8000", "--access-logfile", "-", "backend.app:app"]
