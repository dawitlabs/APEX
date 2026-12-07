import Testing
import TrailmarkCore

@Test func averageSpeedIsNilWithoutElapsedTime() {
    let activity = Activity(
        id: "a1",
        accountID: "account-1",
        kind: .run,
        elapsedSeconds: 0,
        distanceMetres: 1200
    )
    #expect(activity.averageSpeed == nil)
}

@Test func averageSpeedIsDistanceOverTime() {
    let activity = Activity(
        id: "a2",
        accountID: "account-1",
        kind: .run,
        elapsedSeconds: 600,
        distanceMetres: 3000
    )
    #expect(activity.averageSpeed == 5)
}

@Test func clockAccumulatesAcrossPauses() {
    var clock = SessionClock()
    clock.start(at: 100)
    clock.pause(at: 130)
    clock.start(at: 200)
    #expect(clock.elapsed(at: 210) == 40)
}

@Test func clockIgnoresTimeWhilePaused() {
    var clock = SessionClock()
    clock.start(at: 10)
    clock.pause(at: 20)
    #expect(clock.elapsed(at: 9_999) == 10)
}
