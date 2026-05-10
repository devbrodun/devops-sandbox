from flask import Flask, jsonify
import os, time

app = Flask(__name__)
START = time.time()

@app.route("/")
def home():
    return jsonify({
        "env_id": os.environ.get("ENV_ID", "unknown"),
        "message": "Hello from DevOps Sandbox!",
        "uptime_seconds": round(time.time() - START, 2)
    })

@app.route("/health")
def health():
    return jsonify({"status": "ok", "env_id": os.environ.get("ENV_ID", "unknown")}), 200

if __name__ == "__main__":
    app.run(host="0.0.0.0", port=5000)
