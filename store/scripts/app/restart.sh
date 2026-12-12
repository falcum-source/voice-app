pkill -f "node server.mjs"; sleep 1
cd /home/user/voice-app/server && (LIVEKIT_URL=ws://127.0.0.1:7880 LIVEKIT_API_KEY=devkey LIVEKIT_API_SECRET=secretsecretsecretsecretsecretsecret PORT=8090 DATA_DIR=/tmp/claude-0/s/714088452729/scratchpad/app/data TRUST_PROXY=0 nohup node server.mjs > /tmp/claude-0/s/714088452729/scratchpad/app/server.log 2>&1 &) ; sleep 3
