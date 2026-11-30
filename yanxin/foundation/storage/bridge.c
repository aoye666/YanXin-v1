#include <moonbit.h>
#include "sqlite3.h"
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

typedef struct MoonSqliteDb {
  sqlite3 *db;
  int last_rc;
} MoonSqliteDb;

typedef struct MoonSqliteStmt {
  sqlite3_stmt *stmt;
  int last_rc;
} MoonSqliteStmt;

static char *copy_path(moonbit_bytes_t bytes, int32_t len) {
  char *out = (char *)malloc((size_t)len + 1);
  if (out == NULL) return NULL;
  memcpy(out, bytes, (size_t)len);
  out[len] = '\0';
  return out;
}

MoonSqliteDb *moonbit_sqlite_open(moonbit_bytes_t path, int32_t path_len, int32_t flags) {
  MoonSqliteDb *handle = (MoonSqliteDb *)malloc(sizeof(MoonSqliteDb));
  if (handle == NULL) return NULL;
  handle->db = NULL;
  handle->last_rc = SQLITE_NOMEM;
  char *cpath = copy_path(path, path_len);
  if (cpath == NULL) return handle;
  handle->last_rc = sqlite3_open_v2(cpath, &handle->db, flags, NULL);
  free(cpath);
  if (handle->db != NULL) {
    sqlite3_busy_timeout(handle->db, 5000);
  }
  return handle;
}

int32_t moonbit_sqlite_db_ok(MoonSqliteDb *handle) {
  return handle != NULL && handle->db != NULL ? 1 : 0;
}

void moonbit_sqlite_close(MoonSqliteDb *handle) {
  if (handle == NULL) return;
  if (handle->db != NULL) sqlite3_close(handle->db);
  free(handle);
}

moonbit_bytes_t moonbit_sqlite_errmsg(MoonSqliteDb *handle) {
  const char *msg = "sqlite handle is null";
  if (handle != NULL && handle->db != NULL) {
    msg = sqlite3_errmsg(handle->db);
  } else if (handle != NULL && handle->last_rc != SQLITE_OK) {
    msg = sqlite3_errstr(handle->last_rc);
  }
  int32_t len = (int32_t)strlen(msg);
  moonbit_bytes_t out = moonbit_make_bytes(len, 0);
  memcpy(out, msg, (size_t)len);
  return out;
}

int32_t moonbit_sqlite_exec(MoonSqliteDb *handle, moonbit_bytes_t sql, int32_t sql_len) {
  if (handle == NULL || handle->db == NULL) return SQLITE_MISUSE;
  char *csql = copy_path(sql, sql_len);
  if (csql == NULL) return SQLITE_NOMEM;
  char *err = NULL;
  handle->last_rc = sqlite3_exec(handle->db, csql, NULL, NULL, &err);
  if (err != NULL) sqlite3_free(err);
  free(csql);
  return handle->last_rc;
}

MoonSqliteStmt *moonbit_sqlite_prepare(MoonSqliteDb *handle, moonbit_bytes_t sql, int32_t sql_len) {
  MoonSqliteStmt *out = (MoonSqliteStmt *)malloc(sizeof(MoonSqliteStmt));
  if (out == NULL) return NULL;
  out->stmt = NULL;
  out->last_rc = SQLITE_NOMEM;
  if (handle == NULL || handle->db == NULL) {
    out->last_rc = SQLITE_MISUSE;
    return out;
  }
  char *csql = copy_path(sql, sql_len);
  if (csql == NULL) return out;
  out->last_rc = sqlite3_prepare_v2(handle->db, csql, -1, &out->stmt, NULL);
  free(csql);
  return out;
}

int32_t moonbit_sqlite_stmt_ok(MoonSqliteStmt *stmt) {
  return stmt != NULL && stmt->stmt != NULL ? 1 : 0;
}

int32_t moonbit_sqlite_step(MoonSqliteStmt *stmt) {
  if (stmt == NULL || stmt->stmt == NULL) return SQLITE_MISUSE;
  stmt->last_rc = sqlite3_step(stmt->stmt);
  return stmt->last_rc;
}

int32_t moonbit_sqlite_column_count(MoonSqliteStmt *stmt) {
  if (stmt == NULL || stmt->stmt == NULL) return 0;
  return sqlite3_column_count(stmt->stmt);
}

int32_t moonbit_sqlite_column_type(MoonSqliteStmt *stmt, int32_t index) {
  if (stmt == NULL || stmt->stmt == NULL) return SQLITE_NULL;
  return sqlite3_column_type(stmt->stmt, index);
}

int64_t moonbit_sqlite_column_int64(MoonSqliteStmt *stmt, int32_t index) {
  if (stmt == NULL || stmt->stmt == NULL) return 0;
  return sqlite3_column_int64(stmt->stmt, index);
}

int32_t moonbit_sqlite_column_int32(MoonSqliteStmt *stmt, int32_t index) {
  return (int32_t)moonbit_sqlite_column_int64(stmt, index);
}

double moonbit_sqlite_column_double(MoonSqliteStmt *stmt, int32_t index) {
  if (stmt == NULL || stmt->stmt == NULL) return 0.0;
  return sqlite3_column_double(stmt->stmt, index);
}

moonbit_bytes_t moonbit_sqlite_column_text(MoonSqliteStmt *stmt, int32_t index) {
  if (stmt == NULL || stmt->stmt == NULL) return moonbit_make_bytes(0, 0);
  const unsigned char *text = sqlite3_column_text(stmt->stmt, index);
  int32_t len = sqlite3_column_bytes(stmt->stmt, index);
  moonbit_bytes_t out = moonbit_make_bytes(len, 0);
  if (text != NULL && len > 0) memcpy(out, text, (size_t)len);
  return out;
}

void moonbit_sqlite_finalize(MoonSqliteStmt *stmt) {
  if (stmt == NULL) return;
  if (stmt->stmt != NULL) sqlite3_finalize(stmt->stmt);
  free(stmt);
}

int64_t moonbit_sqlite_last_insert_rowid(MoonSqliteDb *handle) {
  if (handle == NULL || handle->db == NULL) return 0;
  return sqlite3_last_insert_rowid(handle->db);
}

int32_t moonbit_sqlite_changes(MoonSqliteDb *handle) {
  if (handle == NULL || handle->db == NULL) return 0;
  return sqlite3_changes(handle->db);
}
