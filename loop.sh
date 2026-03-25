for i in $(seq 1 10); do
  curl -s -X POST http://localhost:8080/v1/chat/completions \
    -H "Content-Type: application/json" \
    -d '{
    "model": "anthropic/claude-sonnet-4-6",
      "messages": [{"role": "user", "content": "What is request number '"$i"'? Reply briefly."}],
      "max_tokens": 50
    }' &
done
wait
echo "All requests completed!"