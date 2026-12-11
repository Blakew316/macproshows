import Foundation

// Runs every test (Tests/run.sh builds this). `Tests/run.sh Wire` runs only the tests with "Wire" in their names.
setvbuf(stdout, nil, _IOLBF, 0)
cryptoTests()
wireTests()
directTests()
keysTests()
commandsTests()
lanTests()
screensTests()
helperTests()
phoneTests()
playRulesTests()
drivePiecesTests()
settleTests()
print("\(passed) checks passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)
