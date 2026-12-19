typedef struct sqlite3 sqlite3;
typedef struct sqlite3_stmt sqlite3_stmt;
typedef void (*sqlite3_destructor_type)(void*);
#define SQLITE_OK 0
#define SQLITE_ROW 100
#define SQLITE_DONE 101
#define SQLITE_OPEN_READONLY 1
#define SQLITE_OPEN_READWRITE 2
#define SQLITE_OPEN_CREATE 4
int sqlite3_open_v2(const char*,sqlite3**,int,const char*);
int sqlite3_close(sqlite3*);
const char *sqlite3_errmsg(sqlite3*);
int sqlite3_prepare_v2(sqlite3*,const char*,int,sqlite3_stmt**,const char**);
int sqlite3_finalize(sqlite3_stmt*);
int sqlite3_step(sqlite3_stmt*);
int sqlite3_bind_text(sqlite3_stmt*,int,const char*,int,sqlite3_destructor_type);
int sqlite3_bind_blob(sqlite3_stmt*,int,const void*,int,sqlite3_destructor_type);
const unsigned char *sqlite3_column_text(sqlite3_stmt*,int);
int sqlite3_column_int(sqlite3_stmt*,int);
int sqlite3_column_bytes(sqlite3_stmt*,int);
const void *sqlite3_column_blob(sqlite3_stmt*,int);
