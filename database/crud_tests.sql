
-- crud_tests.sql - test queries for momo_sms_db
-- Run database_setup.sql first. Take a screenshot of each result.
-- Tests marked "EXPECTED ERROR" must fail: that proves the rule works.

USE momo_sms_db;

-- ---------- CREATE ----------
-- C1: add a new user
INSERT INTO users (full_name, phone_number, user_type)
VALUES ('Robert Brown', '250788000111', 'person');

-- C2: add a new SMS, a transaction for it, and its two participants
INSERT INTO sms_messages (body, sms_date, date_sent, service_center, message_type, parse_status)
VALUES ('You have received 5000 RWF from Robert Brown (250788000111) on your mobile money account at 2024-11-01 10:00:00. Your new balance:9000 RWF. Financial Transaction Id: 11111111111.',
        '2024-11-01 10:00:05', '2024-11-01 10:00:00', '+250788110381', 'incoming_money', 'parsed');
SET @new_sms = LAST_INSERT_ID();

INSERT INTO transactions (sms_id, mtn_tx_ref, category_id, amount, fee, balance_after, transaction_datetime)
VALUES (@new_sms, '11111111111', 1, 5000.00, 0.00, 9000.00, '2024-11-01 10:00:00');
SET @new_tx = LAST_INSERT_ID();

INSERT INTO transaction_participants (transaction_id, user_id, role)
VALUES (@new_tx, (SELECT user_id FROM users WHERE full_name = 'Robert Brown'), 'sender'),
       (@new_tx, 1, 'receiver');

-- ---------- READ ----------
-- R1: all transactions with sender, receiver and category
SELECT * FROM v_transaction_details ORDER BY transaction_datetime;

-- R2: total money in and out per category
SELECT c.category_name, c.direction, COUNT(*) AS nb_transactions,
       SUM(t.amount) AS total_amount, SUM(t.fee) AS total_fees
FROM transactions t
JOIN transaction_categories c ON c.category_id = t.category_id
WHERE t.status = 'completed'
GROUP BY c.category_name, c.direction
ORDER BY total_amount DESC;

-- R3: who shares a phone number? (data quality check)
SELECT phone_number, COUNT(*) AS nb_names, GROUP_CONCAT(full_name SEPARATOR ', ') AS names
FROM users
WHERE phone_number IS NOT NULL
GROUP BY phone_number
HAVING COUNT(*) > 1;

-- R4: reversal and its original payment (self-reference)
SELECT r.transaction_id AS reversal_id, r.amount, o.transaction_id AS original_id, o.status AS original_status
FROM transactions r
JOIN transactions o ON o.transaction_id = r.reversed_transaction_id;

-- R5: SMS that did not become a transaction, with their logs
SELECT s.sms_id, s.message_type, s.parse_status, l.event_type, l.log_level
FROM sms_messages s
LEFT JOIN transactions t ON t.sms_id = s.sms_id
LEFT JOIN system_logs l ON l.sms_id = s.sms_id
WHERE t.transaction_id IS NULL;

-- R6: business rule check - must return ZERO rows
SELECT * FROM v_incomplete_transactions;

--R7: top 5 users who received the most money (excluding account owner)
SELECT u.full_name, u.user_type, COUNT(*) AS nb_transactions, SUM(t.amount) AS total_amount
FROM transaction_participants p
JOIN users u ON u.user_id = p.user_id
JOIN transactions t ON t.transaction_id = p.transaction_id
WHERE u.is_account_owner = FALSE AND t.status = 'completed'
GROUP BY u.user_id, u.full_name, u.user_type
ORDER BY total_amount DESC LIMIT 5;


-- ---------- UPDATE ----------
-- U1: mark a transaction as reversed
UPDATE transactions SET status = 'reversed' WHERE transaction_id = @new_tx;
SELECT transaction_id, status FROM transactions WHERE transaction_id = @new_tx;

-- U2: add the missing merchant code of a merchant
UPDATE users SET merchant_code = '99999' WHERE full_name = 'ESICIA LTD';
SELECT user_id, full_name, user_type, merchant_code FROM users WHERE full_name = 'ESICIA LTD';

-- ---------- DELETE ----------
-- D1: delete a log row
DELETE FROM system_logs WHERE event_type = 'SKIPPED_NOTICE';
SELECT COUNT(*) AS logs_left FROM system_logs;

-- D2: delete a transaction. Its participants are removed too (ON DELETE CASCADE)
DELETE FROM transactions WHERE transaction_id = @new_tx;
SELECT COUNT(*) AS participants_left_for_deleted_tx
FROM transaction_participants WHERE transaction_id = @new_tx;   -- expected: 0


-- RULE TESTS - each statement below must FAIL (EXPECTED ERROR)

-- E1: negative amount (CHECK chk_tx_amount)
INSERT INTO transactions (sms_id, category_id, amount, transaction_datetime)
VALUES (10, 1, -50.00, '2024-12-01 10:00:00');

-- E2: duplicate transaction reference (UNIQUE uq_tx_mtn_ref)
INSERT INTO sms_messages (body, sms_date, message_type) VALUES ('test sms for E2', NOW(), 'payment');
INSERT INTO transactions (sms_id, mtn_tx_ref, category_id, amount, transaction_datetime)
VALUES (LAST_INSERT_ID(), '76662021700', 4, 100.00, '2024-12-01 10:00:00');

-- E3: exact same SMS inserted twice (UNIQUE content_hash)
INSERT INTO sms_messages (body, sms_date, message_type)
VALUES ('Yello!Umaze kugura 2000Rwf(1GB)/30days igura 2,000 RWF', NOW(), 'bundle_notice');

-- E4: a second account owner (UNIQUE uq_single_owner)
INSERT INTO users (full_name, user_type, is_account_owner) VALUES ('Second Owner', 'person', TRUE);

-- E5: same name and same phone twice (UNIQUE uq_user_identity)
INSERT INTO users (full_name, phone_number) VALUES ('Linda Green', '250795963036');

-- E6: bad phone format (CHECK chk_users_phone)
INSERT INTO users (full_name, phone_number) VALUES ('Bad Phone', '25079abc');

-- E7: user as sender and receiver of the same transaction (trigger)
INSERT INTO transaction_participants (transaction_id, user_id, role) VALUES (1, 2, 'receiver');

-- E8: a transaction that reverses itself (trigger)
UPDATE transactions SET reversed_transaction_id = 5 WHERE transaction_id = 5;

-- E9: transaction with a category that does not exist (FOREIGN KEY)
INSERT INTO sms_messages (body, sms_date, message_type) VALUES ('test sms for E9', NOW(), 'payment');
INSERT INTO transactions (sms_id, category_id, amount, transaction_datetime)
VALUES (LAST_INSERT_ID(), 999, 100.00, '2024-12-01 10:00:00');

-- E10: delete a user who is used in transactions (ON DELETE RESTRICT)
DELETE FROM users WHERE user_id = 1;
