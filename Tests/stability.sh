set -eu
ulimit -c 0
dir=$(mktemp -d)
swiftc -parse-as-library -swift-version 5 Sources/Services/JobQueue.swift Sources/Services/ModelScheduler.swift Tests/StabilityTests.swift -o "$dir/test"
for i in $(seq 1 30); do
    status=0
    "$dir/test" crash "$dir" || status=$?
    test "$status" = 137
    "$dir/test" resume "$dir"
done
echo "PASS 30 SIGKILL recovery cycles"
"$dir/test" checks "$dir"
