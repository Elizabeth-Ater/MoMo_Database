<<<<<<< HEAD
MoMo DSA detailed work through
=======
# MoMo SMS Data Processing System - Database

Database design and implementation (Week 2) for a system that reads mobile money (MoMo) SMS messages from an XML export, extracts the transactions, and stores them in MySQL. JSON examples show how the data is returned by an API.

## Repository structure

| Folder | Content |
|---|---|
| `Database/` | `database_setup.sql` (tables, constraints, indexes, triggers, views, sample data) and `crud_tests.sql` (CRUD tests and rule tests) |
| `Docs/` | ERD diagram, design document (PDF) and AI usage log |
| `Examples/` | JSON examples, JSON schemas and the SQL to JSON mapping (`json_sql_mapping.md`) |

## Database design

![ERD](Docs/ERD%20Diagram.jpeg)

The database `momo_sms_db` has **6 tables**:

| Table | Purpose |
|---|---|
| `sms_messages` | Every raw SMS from the XML file, including OTPs and notices that are not transactions |
| `transactions` | One row per SMS that contains a real money movement |
| `transaction_categories` | Transaction types (incoming money, payment, airtime, cash power, ...) |
| `users` | Everyone in an SMS: the account owner, people, merchants, agents, banks, services |
| `transaction_participants` | Junction table that resolves the many-to-many relationship between `users` and `transactions` |
| `system_logs` | Processing history of the SMS parser (skipped, failed or special cases) |

### Relationships

- `sms_messages` 1 : 0..1 `transactions` (an SMS becomes at most one transaction)
- `transaction_categories` 1 : M `transactions`
- `users` M : N `transactions`, resolved by `transaction_participants` (each row stores the user's role: sender, receiver, agent, merchant or bank)
- `sms_messages` 1 : M `system_logs`, and `transactions` 1 : M `system_logs` (optional)
- `transactions` 0..1 : M `transactions` (self reference: `reversed_transaction_id` links a reversal to the original transaction)

### Rules that protect the data

- **Foreign keys** everywhere, with `RESTRICT` on parents that must not disappear (users, categories, SMS) and `CASCADE` on dependent rows (participants).
- **CHECK constraints:** amount > 0, fee >= 0, balance >= 0, currency is 3 capital letters, phone number format, non-empty names and SMS body.
- **UNIQUE constraints:** one transaction per SMS, unique MTN transaction reference, unique category name, unique (name, phone) per user.
- **No duplicate SMS:** `content_hash` is a SHA-256 of the body computed by MySQL and must be unique.
- **Single account owner:** a generated helper column `owner_marker` with a UNIQUE key allows only one owner row.
- **Triggers:** a user cannot be both sender and receiver of the same transaction; a transaction cannot reverse itself.
- **Views:** `v_transaction_details` (readable transaction rows) and `v_incomplete_transactions` (must return zero rows).
- **Indexes** on dates, status, category + date, phone number, user type and log level.

## How to run

Requires MySQL 8.0 or newer.

```bash
mysql -u root -p < Database/database_setup.sql   # creates momo_sms_db and loads the sample data
mysql -u root -p < Database/crud_tests.sql       # runs CRUD tests and the rule tests
```

In `crud_tests.sql` the statements named `E1` to `E10` must fail. Each error proves that a rule works.

## JSON modeling

`Examples/` contains one example and one JSON schema for each entity, a complete nested transaction (`transaction_full_withdrawal.json`, `transaction_full_reversal.json`) with its category, SMS, participants with their user details and logs, and an API list response (`transactions_list_response.json`). All JSON field names equal the SQL column names. See [Examples/json_sql_mapping.md](Examples/json_sql_mapping.md) for the type rules and the table to JSON mapping.

## Documentation

- ERD: `Docs/ERD Diagram.jpeg`
- Design document (ERD, rationale, data dictionary, sample queries, security rules): `Docs/Database Design Document.pdf`
- AI usage log: `Docs/AI Usage Log.pdf`

## Team

Contributions are visible in the commit history. The team participation sheet and the Scrum board are submitted separately.
>>>>>>> 1d9d774b1c1e744e1dcd8d1dc6556fbc86fe1851
