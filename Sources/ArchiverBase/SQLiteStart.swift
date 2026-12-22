import CSQLCipher

/// Once per process, and shared by every engine. SQLite says it is ready before SQLCipher has finished setting
/// itself up, so two threads that open their first database at the same instant could fail. A flag in each
/// engine is not enough: four of them start together here.
public enum SQLiteStart {
    public static let result: Int32 = sqlite3_initialize()
}
