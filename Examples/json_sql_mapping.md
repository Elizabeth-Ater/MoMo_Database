# SQL to JSON mapping (MoMo SMS database)

All JSON field names are the same as the SQL column names (snake_case).
Example files are in this `/examples` folder. Sample values come from `database_setup.sql`.

## 1. Data type rules

| MySQL type | JSON type | Example |
|---|---|---|
| `INT`, `BIGINT` | number (integer) | `"transaction_id": 9` |
| `DECIMAL(12,2)` | number | `"amount": 20000.0` |
| `VARCHAR`, `CHAR`, `TEXT` | string | `"currency": "RWF"` |
| `ENUM` | string (one of the allowed values) | `"status": "completed"` |
| `BOOLEAN` (0 or 1) | `true` / `false` | `"is_account_owner": true` |
| `DATETIME` (`2024-05-26 02:10:27`) | string in ISO 8601 (`2024-05-26T02:10:27`), no timezone | `"sms_date": "2024-05-26T02:10:34"` |
| `NULL` | `null` | `"token": null` |

## 2. Table to JSON object (example + schema)

Each main entity has an **example** (real values from the sample data) and a **JSON schema** (the rules every example must follow).

| SQL table | JSON example | JSON schema | Notes |
|---|---|---|---|
| `users` | `user.json` | `user.schema.json` | Same columns. `owner_marker` (helper column) is **not** exported |
| `transaction_categories` | `transaction_category.json` | `transaction_category.schema.json` | Same columns |
| `sms_messages` | `sms_message.json` | `sms_message.schema.json` | `content_hash` (computed by MySQL) is **not** exported |
| `transactions` | `transaction.json` | `transaction.schema.json` | Flat version: foreign keys `sms_id`, `category_id`, `reversed_transaction_id` stay as numbers |
| `transaction_participants` | `transaction_participant.json` | `transaction_participant.schema.json` | Flat version with `transaction_id` and `user_id` |
| `system_logs` | `system_log.json` | `system_log.schema.json` | Same columns |
| transaction + all related tables | `transaction_full_withdrawal.json`, `transaction_full_reversal.json` | `transaction_full.schema.json` | Nested version, see section 3 |
| view `v_transaction_details` | `transactions_list_response.json` | none | Example of an API list response (`data` + `pagination`) |

### How the schema rules match the SQL rules

| SQL rule | JSON schema rule |
|---|---|
| `NOT NULL` | field is in `required` and its type has no `null` |
| `NULL` allowed | type is `["string", "null"]` (or number, integer) |
| `VARCHAR(n)` | `"maxLength": n` |
| `ENUM(...)` | `"enum": [...]` with the same values |
| `CHECK (amount > 0)` | `"exclusiveMinimum": 0` |
| `CHECK (fee >= 0)` | `"minimum": 0` |
| `CHECK` currency is 3 capital letters | `"pattern": "^[A-Z]{3}$"` |
| `CHECK` phone format | `"pattern": "^[0-9*+]+$"` |
| `DATETIME` | string with the pattern `YYYY-MM-DDTHH:MM:SS` (no timezone) |
| A column that does not exist | `"additionalProperties": false` rejects unknown fields |

## 3. Complete transaction (nested): `transaction_full_*.json`

Files: `transaction_full_withdrawal.json` (owner and an agent) and `transaction_full_reversal.json` (reversal with a link to the original).
Schema: `transaction_full.schema.json`.

| JSON path | Comes from SQL | How |
|---|---|---|
| `transaction_id`, `mtn_tx_ref`, `amount`, `fee`, `balance_after`, `currency`, `transaction_datetime`, `token`, `status` | `transactions.*` | Copied directly |
| `category` (object) | `transaction_categories` | `JOIN` on `transactions.category_id` |
| `participants` (array) | `transaction_participants` | One array item per row with the same `transaction_id` |
| `participants[].role` | `transaction_participants.role` | Copied |
| `participants[].user` (object) | `users` | `JOIN` on `transaction_participants.user_id` |
| `sms` (object) | `sms_messages` | `JOIN` on `transactions.sms_id` (1:1) |
| `reversed_transaction` (object or `null`) | `transactions` (self-join) | `JOIN` on `transactions.reversed_transaction_id`. Only a short summary (`transaction_id`, `mtn_tx_ref`, `amount`, `status`) to avoid endless nesting |
| `logs` (array) | `system_logs` | Rows with the same `transaction_id` |

### Foreign keys are replaced by nested objects
In the nested JSON, `sms_id`, `category_id` and `user_id` do not appear as separate fields.
The related object is nested instead, and it contains its own id.

### Junction table becomes an array
`transaction_participants` links `users` and `transactions` (many-to-many).
In JSON it becomes the `participants` array. Each item has the `role` and the nested `user`.

## 4. Relationship to JSON shape

| SQL relationship | JSON shape |
|---|---|
| `transactions` N : 1 `transaction_categories` | nested object `category` |
| `transactions` 1 : 1 `sms_messages` | nested object `sms` |
| `transactions` M : N `users` (via `transaction_participants`) | array `participants` of `{role, user}` |
| `transactions` 1 : N `system_logs` | array `logs` |
| `transactions` self-reference (reversal) | object `reversed_transaction` or `null` |

## 5. Choices to explain in the design document

- **Money as numbers:** simple to read. Some payment APIs use strings to avoid rounding problems.
- **No timezone in dates:** the database stores `DATETIME` without a timezone, so the JSON does the same.
- **Sensitive data:** phone numbers in the SMS are partly masked (`*********013`). We keep them as they are.
- **`created_at` in log examples** is only an illustration. In the database it is the time the row was inserted.

## 6. How to check the JSON files

Run `python validate_json.py` in the `examples` folder (needs `pip install jsonschema`).
It checks that all 8 examples pass their schema, and that 8 deliberately broken examples
(wrong status, negative amount, amount as text, small-letter currency, missing field,
wrong user type, bad phone number, unknown field) are rejected.

## 7. API response examples

`transactions_list_response.json` shows what an API would return for a list of transactions:
a `data` array (one short summary per transaction, from the view `v_transaction_details`)
and a `pagination` object. `transaction_full_*.json` show the response for one transaction with all its related data.
No API exists yet in Week 2. The files only show the shape of the data.

## 8. SQL used to build the nested transaction (idea)

```sql
SELECT t.*, c.category_name, c.direction, c.description,
       p.participant_id, p.role, u.*
FROM transactions t
JOIN transaction_categories c ON c.category_id = t.category_id
JOIN transaction_participants p ON p.transaction_id = t.transaction_id
JOIN users u ON u.user_id = p.user_id
WHERE t.transaction_id = 9;
```
The application groups the rows of `p` and `u` into the `participants` array.
