FROM python:3.12-slim

WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

COPY formatter.py bridge.py ./
VOLUME ["/data"]
ENV TG_SESSION_NAME=/data/ghostgram_push_bridge

CMD ["python", "-u", "bridge.py"]
