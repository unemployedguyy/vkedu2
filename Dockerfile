FROM python:3.12-slim
RUN pip install --no-cache-dir "psycopg[binary]==3.2.9" "deltalake==0.25.5" "pyarrow==19.0.1"
WORKDIR /app
COPY history.py .
CMD ["python", "-u", "history.py"]
