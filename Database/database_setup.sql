-- MoMo SMS Data Processing System - database_setup.sql
-- Week 2: database design and implementation (MySQL 8.0+)
--
-- Tables (6): users, transaction_categories, sms_messages,
--             transactions, transaction_participants, system_logs
-- Many-to-many: users <-> transactions via transaction_participants
-- Source data: modified_sms_v2.xml (1,691 SMS from "M-Money")

DROP DATABASE IF EXISTS momo_sms_db;
CREATE DATABASE momo_sms_db
  CHARACTER SET utf8mb4
  COLLATE utf8mb4_unicode_ci;
USE momo_sms_db;


-- 1. USERS
-- Everyone who appears in an SMS: the account owner, people, merchants,
-- agents, banks and services.
-- NOTE: the same phone number appears next to different names in the
-- XML, so phone_number is NOT unique on its own. We use
-- UNIQUE (full_name, phone_number) instead.

CREATE TABLE users (
  user_id          INT UNSIGNED NOT NULL AUTO_INCREMENT COMMENT 'Primary key of the user',
  full_name        VARCHAR(100) NOT NULL COMMENT 'Name exactly as written in the SMS',
  phone_number     VARCHAR(20)  NULL COMMENT 'Phone number; may be masked like *********013; NULL for merchants',
  merchant_code    VARCHAR(20)  NULL COMMENT 'Merchant code written after the name, e.g. 12845',
  account_number   VARCHAR(20)  NULL COMMENT 'Mobile money account number (account owner only)',
  user_type        ENUM('person','merchant','agent','bank','service') NOT NULL DEFAULT 'person'
                   COMMENT 'What kind of party this is',
  is_account_owner BOOLEAN NOT NULL DEFAULT FALSE COMMENT 'TRUE for the owner of the phone that received the SMS',
  created_at       DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT 'When the row was created',
  -- helper column: 1 for the owner, NULL for everybody else (used to allow only ONE owner)
  owner_marker     TINYINT GENERATED ALWAYS AS (IF(is_account_owner, 1, NULL)) VIRTUAL
                   COMMENT 'Helper for the single-owner rule. Do not insert into it',
  PRIMARY KEY (user_id),
  UNIQUE KEY uq_user_identity (full_name, phone_number),
  UNIQUE KEY uq_single_owner (owner_marker),
  KEY idx_users_phone (phone_number),
  KEY idx_users_type (user_type),
  CONSTRAINT chk_users_name  CHECK (CHAR_LENGTH(TRIM(full_name)) > 0),
  CONSTRAINT chk_users_phone CHECK (phone_number IS NULL OR phone_number REGEXP '^[0-9*+]+$')
) ENGINE=InnoDB COMMENT='People, merchants, agents, banks and services found in the SMS';


-- 2. TRANSACTION_CATEGORIES

CREATE TABLE transaction_categories (
  category_id   INT UNSIGNED NOT NULL AUTO_INCREMENT COMMENT 'Primary key of the category',
  category_name VARCHAR(50)  NOT NULL COMMENT 'Short unique name, e.g. incoming_money',
  direction     ENUM('in','out') NOT NULL COMMENT 'Money comes in or goes out of the owner account',
  description   VARCHAR(255) NULL COMMENT 'What this category means',
  PRIMARY KEY (category_id),
  UNIQUE KEY uq_category_name (category_name),
  CONSTRAINT chk_category_name CHECK (CHAR_LENGTH(TRIM(category_name)) > 0)
) ENGINE=InnoDB COMMENT='Types of MoMo transactions';


-- 3. SMS_MESSAGES
-- Every SMS from the XML, including OTPs and notices that are not
-- transactions.

CREATE TABLE sms_messages (
  sms_id         BIGINT UNSIGNED NOT NULL AUTO_INCREMENT COMMENT 'Primary key of the SMS',
  body           TEXT        NOT NULL COMMENT 'Full raw SMS text (XML attribute body)',
  content_hash   CHAR(64) GENERATED ALWAYS AS (SHA2(body, 256)) STORED
                 COMMENT 'SHA-256 of body, computed by MySQL; blocks exact duplicate SMS',
  sms_date       DATETIME    NOT NULL COMMENT 'When the SMS was received (XML date)',
  date_sent      DATETIME    NULL COMMENT 'When the SMS was sent (XML date_sent)',
  service_center VARCHAR(20) NULL COMMENT 'SMS service center number (XML service_center)',
  message_type   VARCHAR(30) NOT NULL COMMENT 'Type found by the parser, e.g. incoming_money, otp',
  parse_status   ENUM('parsed','skipped','failed') NOT NULL DEFAULT 'parsed' COMMENT 'Result of processing this SMS',
  PRIMARY KEY (sms_id),
  UNIQUE KEY uq_sms_content_hash (content_hash),
  KEY idx_sms_date (sms_date),
  KEY idx_sms_status_type (parse_status, message_type),
  CONSTRAINT chk_sms_body CHECK (CHAR_LENGTH(body) > 0)
) ENGINE=InnoDB COMMENT='Raw SMS messages read from the XML file';


-- 4. TRANSACTIONS
-- One row per SMS that contains a real money movement.

CREATE TABLE transactions (
  transaction_id          BIGINT UNSIGNED NOT NULL AUTO_INCREMENT COMMENT 'Primary key of the transaction',
  sms_id                  BIGINT UNSIGNED NOT NULL COMMENT 'FK to sms_messages: the SMS this came from (1 SMS = at most 1 transaction)',
  mtn_tx_ref              VARCHAR(20)  NULL COMMENT 'TxId or Financial Transaction Id from the SMS; NULL when the SMS has none',
  category_id             INT UNSIGNED NOT NULL COMMENT 'FK to transaction_categories',
  amount                  DECIMAL(12,2) NOT NULL COMMENT 'Amount of money, commas removed',
  fee                     DECIMAL(10,2) NOT NULL DEFAULT 0.00 COMMENT 'Fee charged for the transaction',
  balance_after           DECIMAL(14,2) NULL COMMENT 'New balance written in the SMS; NULL if empty',
  currency                CHAR(3) NOT NULL DEFAULT 'RWF' COMMENT 'Currency code',
  transaction_datetime    DATETIME NOT NULL COMMENT 'Date and time written inside the SMS text',
  token                   VARCHAR(30) NULL COMMENT 'Cash Power token, when present',
  status                  ENUM('completed','failed','reversed') NOT NULL DEFAULT 'completed' COMMENT 'Outcome of the transaction',
  reversed_transaction_id BIGINT UNSIGNED NULL COMMENT 'Self FK: on a reversal row, the original transaction that was reversed',
  PRIMARY KEY (transaction_id),
  UNIQUE KEY uq_tx_sms (sms_id),
  UNIQUE KEY uq_tx_mtn_ref (mtn_tx_ref),
  KEY idx_tx_datetime (transaction_datetime),
  KEY idx_tx_category_date (category_id, transaction_datetime),
  KEY idx_tx_status (status),
  KEY idx_tx_reversed (reversed_transaction_id),
  CONSTRAINT fk_tx_sms      FOREIGN KEY (sms_id)      REFERENCES sms_messages (sms_id)
    ON DELETE RESTRICT ON UPDATE CASCADE,
  CONSTRAINT fk_tx_category FOREIGN KEY (category_id) REFERENCES transaction_categories (category_id)
    ON DELETE RESTRICT ON UPDATE CASCADE,
  CONSTRAINT fk_tx_reversed FOREIGN KEY (reversed_transaction_id) REFERENCES transactions (transaction_id)
    ON DELETE SET NULL ON UPDATE CASCADE,
  CONSTRAINT chk_tx_amount   CHECK (amount > 0),
  CONSTRAINT chk_tx_fee      CHECK (fee >= 0),
  CONSTRAINT chk_tx_balance  CHECK (balance_after IS NULL OR balance_after >= 0),
  CONSTRAINT chk_tx_currency CHECK (currency REGEXP '^[A-Z]{3}$')
) ENGINE=InnoDB COMMENT='Money movements parsed from SMS messages';


-- 5. TRANSACTION_PARTICIPANTS  (junction table: users <-> transactions)

CREATE TABLE transaction_participants (
  participant_id BIGINT UNSIGNED NOT NULL AUTO_INCREMENT COMMENT 'Primary key',
  transaction_id BIGINT UNSIGNED NOT NULL COMMENT 'FK to transactions',
  user_id        INT UNSIGNED    NOT NULL COMMENT 'FK to users',
  role           ENUM('sender','receiver','agent','merchant','bank') NOT NULL COMMENT 'Part this user plays in the transaction',
  PRIMARY KEY (participant_id),
  UNIQUE KEY uq_participant (transaction_id, user_id, role),
  KEY idx_part_user_role (user_id, role),
  CONSTRAINT fk_part_tx   FOREIGN KEY (transaction_id) REFERENCES transactions (transaction_id)
    ON DELETE CASCADE ON UPDATE CASCADE,
  CONSTRAINT fk_part_user FOREIGN KEY (user_id) REFERENCES users (user_id)
    ON DELETE RESTRICT ON UPDATE CASCADE
) ENGINE=InnoDB COMMENT='Who took part in each transaction, and in what role';


-- 6. SYSTEM_LOGS

CREATE TABLE system_logs (
  log_id         BIGINT UNSIGNED NOT NULL AUTO_INCREMENT COMMENT 'Primary key of the log row',
  sms_id         BIGINT UNSIGNED NOT NULL COMMENT 'FK to sms_messages: the SMS being processed',
  transaction_id BIGINT UNSIGNED NULL COMMENT 'FK to transactions; NULL when no transaction was created',
  event_type     VARCHAR(40) NOT NULL COMMENT 'What happened, e.g. SKIPPED_OTP, SHARED_PHONE',
  log_level      ENUM('INFO','WARN','ERROR') NOT NULL DEFAULT 'INFO' COMMENT 'Severity',
  message        TEXT NOT NULL COMMENT 'Details of the event',
  created_at     DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT 'When the event was logged',
  PRIMARY KEY (log_id),
  KEY idx_log_sms (sms_id),
  KEY idx_log_tx (transaction_id),
  KEY idx_log_level_date (log_level, created_at),
  CONSTRAINT fk_log_sms FOREIGN KEY (sms_id) REFERENCES sms_messages (sms_id)
    ON DELETE CASCADE ON UPDATE CASCADE,
  CONSTRAINT fk_log_tx  FOREIGN KEY (transaction_id) REFERENCES transactions (transaction_id)
    ON DELETE SET NULL ON UPDATE CASCADE,
  CONSTRAINT chk_log_event CHECK (CHAR_LENGTH(TRIM(event_type)) > 0)
) ENGINE=InnoDB COMMENT='Processing history of the SMS parser';


-- EXTRA RULES: triggers

DELIMITER $$

-- Rule: the same user cannot be both sender and receiver of one transaction
CREATE TRIGGER trg_participants_no_self_transfer
BEFORE INSERT ON transaction_participants
FOR EACH ROW
BEGIN
  IF NEW.role IN ('sender','receiver') AND EXISTS (
       SELECT 1 FROM transaction_participants p
       WHERE p.transaction_id = NEW.transaction_id
         AND p.user_id = NEW.user_id
         AND p.role IN ('sender','receiver')
         AND p.role <> NEW.role) THEN
    SIGNAL SQLSTATE '45000'
      SET MESSAGE_TEXT = 'A user cannot be both sender and receiver of the same transaction';
  END IF;
END$$

-- Rule: a transaction cannot reverse itself
CREATE TRIGGER trg_tx_no_self_reversal
BEFORE UPDATE ON transactions
FOR EACH ROW
BEGIN
  IF NEW.reversed_transaction_id IS NOT NULL
     AND NEW.reversed_transaction_id = NEW.transaction_id THEN
    SIGNAL SQLSTATE '45000'
      SET MESSAGE_TEXT = 'A transaction cannot reverse itself';
  END IF;
END$$

DELIMITER ;


-- VIEWS

-- Business rule check: every transaction needs a sender AND a receiver
-- (or an agent, for cash withdrawals). This view must return ZERO rows.
CREATE VIEW v_incomplete_transactions AS
SELECT t.transaction_id
FROM transactions t
WHERE NOT EXISTS (SELECT 1 FROM transaction_participants p
                  WHERE p.transaction_id = t.transaction_id AND p.role = 'sender')
   OR NOT EXISTS (SELECT 1 FROM transaction_participants p
                  WHERE p.transaction_id = t.transaction_id AND p.role IN ('receiver','agent'));

-- One readable row per transaction (also useful for the JSON examples)
CREATE VIEW v_transaction_details AS
SELECT t.transaction_id, t.mtn_tx_ref, c.category_name, t.amount, t.fee, t.balance_after,
       t.currency, t.transaction_datetime, t.status,
       s.full_name AS sender_name, r.full_name AS receiver_name
FROM transactions t
JOIN transaction_categories c ON c.category_id = t.category_id
LEFT JOIN transaction_participants ps ON ps.transaction_id = t.transaction_id AND ps.role = 'sender'
LEFT JOIN users s ON s.user_id = ps.user_id
LEFT JOIN transaction_participants pr ON pr.transaction_id = t.transaction_id AND pr.role IN ('receiver','agent')
LEFT JOIN users r ON r.user_id = pr.user_id;


-- SAMPLE DATA (DML)
-- Based on real messages from modified_sms_v2.xml.
-- Sample rows marked "invented" are only for testing the reversal link.


-- ---- transaction_categories (10 rows) ----
INSERT INTO transaction_categories (category_id, category_name, direction, description) VALUES
 (1,  'incoming_money',    'in',  'Money received from another person'),
 (2,  'transfer_sent',     'out', 'Money transferred to a person (*165*)'),
 (3,  'bank_deposit',      'in',  'Cash deposited into the mobile money account'),
 (4,  'payment',           'out', 'Payment to a person or merchant'),
 (5,  'airtime_bundle',    'out', 'Airtime or data bundle purchase (*162*)'),
 (6,  'cash_power',        'out', 'Electricity token purchase'),
 (7,  'agent_withdrawal',  'out', 'Cash withdrawal through an agent'),
 (8,  'bank_transfer',     'out', 'Transfer from mobile money to a bank'),
 (9,  'third_party_debit', 'out', 'Debit made by a third party (*164*)'),
 (10, 'reversal',          'in',  'Money returned after a reversed transaction');

-- ---- users (14 rows) ----
INSERT INTO users (user_id, full_name, phone_number, merchant_code, account_number, user_type, is_account_owner) VALUES
 (1,  'Account Owner',         NULL,            NULL,    '36521838', 'person',   TRUE),
 (2,  'Jane Smith',            '*********013',  NULL,    NULL,       'person',   FALSE),
 (3,  'Jane Smith',            NULL,            '12845', NULL,       'merchant', FALSE),
 (4,  'Samuel Carter',         '250791666666',  NULL,    NULL,       'person',   FALSE),
 (5,  'Samuel Carter',         NULL,            '95464', NULL,       'merchant', FALSE),
 (6,  'Agent Sophia',          '250790777777',  NULL,    NULL,       'agent',    FALSE),
 (7,  'Samuel Carter',         '250790777777',  NULL,    NULL,       'person',   FALSE),
 (8,  'Airtime',               NULL,            NULL,    NULL,       'service',  FALSE),
 (9,  'DIRECT PAYMENT LTD',    NULL,            NULL,    NULL,       'service',  FALSE),
 (10, 'Mediatrice UWAYISENGA', '250788658286',  NULL,    NULL,       'person',   FALSE),
 (11, 'ESICIA LTD',            NULL,            NULL,    NULL,       'merchant', FALSE),
 (12, 'Linda Green',           '250795963036',  NULL,    NULL,       'person',   FALSE),
 (13, 'Samuel Carter',         '*********013',  NULL,    NULL,       'person',   FALSE),
 (14, 'Bank',                  NULL,            NULL,    NULL,       'bank',     FALSE);

-- ---- sms_messages (15 rows) ----
INSERT INTO sms_messages (sms_id, body, sms_date, date_sent, service_center, message_type, parse_status) VALUES
 (1,  'You have received 2000 RWF from Jane Smith (*********013) on your mobile money account at 2024-05-10 16:30:51. Message from sender: . Your new balance:2000 RWF. Financial Transaction Id: 76662021700.',
      '2024-05-10 16:30:58', '2024-05-10 16:30:51', '+250788110381', 'incoming_money', 'parsed'),
 (2,  'TxId: 73214484437. Your payment of 1,000 RWF to Jane Smith 12845 has been completed at 2024-05-10 16:31:39. Your new balance: 1,000 RWF. Fee was 0 RWF.Kanda*182*16# wiyandikishe muri poromosiyo ya BivaMoMotima, ugire amahirwe yo gutsindira ibihembo bishimishije.',
      '2024-05-10 16:31:46', '2024-05-10 16:31:38', '+250788110381', 'payment', 'parsed'),
 (3,  'TxId: 51732411227. Your payment of 600 RWF to Samuel Carter 95464 has been completed at 2024-05-10 21:32:32. Your new balance: 400 RWF. Fee was 0 RWF.Kanda*182*16# wiyandikishe muri poromosiyo ya BivaMoMotima, ugire amahirwe yo gutsindira ibihembo bishimishije.',
      '2024-05-10 21:32:40', '2024-05-10 21:32:32', '+250788110381', 'payment', 'parsed'),
 (4,  '*113*R*A bank deposit of 40000 RWF has been added to your mobile money account at 2024-05-11 18:43:49. Your NEW BALANCE :40400 RWF. Cash Deposit::CASH::::0::250795963036.Thank you for using MTN MobileMoney.*EN#',
      '2024-05-11 18:45:36', '2024-05-11 18:43:49', '+250788110381', 'bank_deposit', 'parsed'),
 (5,  '*165*S*10000 RWF transferred to Samuel Carter (250791666666) from 36521838 at 2024-05-11 20:34:47 . Fee was: 100 RWF. New balance: 28300 RWF. Kugura ama inite cg interineti kuri MoMo, Kanda *182*2*1# .*EN#',
      '2024-05-11 20:34:55', '2024-05-11 20:34:47', '+250788110381', 'transfer_sent', 'parsed'),
 (6,  '*162*TxId:13913173274*S*Your payment of 2000 RWF to Airtime with token  has been completed at 2024-05-12 11:41:28. Fee was 0 RWF. Your new balance: 25280 RWF . Message: - -. *EN#',
      '2024-05-12 11:41:35', '2024-05-12 11:41:28', '+250788110381', 'airtime_bundle', 'parsed'),
 (7,  'You have received 25000 RWF from Samuel Carter (*********013) on your mobile money account at 2024-05-14 20:57:36. Message from sender: . Your new balance:29060 RWF. Financial Transaction Id: 43668074924.',
      '2024-05-14 20:58:35', '2024-05-14 20:57:36', '+250788110381', 'incoming_money', 'parsed'),
 (8,  '*164*S*Y''ello,A transaction of 25000 RWF by DIRECT PAYMENT LTD  on your MOMO account was successfully completed at 2024-05-14 21:01:00. Message from debit receiver: . Your new balance:4060 RWF. Fee was 0 RWF. Financial Transaction Id: 13947831685. External Transaction Id: 47842929.*EN#',
      '2024-05-14 21:01:09', '2024-05-14 21:01:00', '+250788110381', 'third_party_debit', 'parsed'),
 (9,  'You Account Owner (*********036) have via agent: Agent Sophia (250790777777), withdrawn 20000 RWF from your mobile money account: 36521838 at 2024-05-26 02:10:27 and you can now collect your money in cash. Your new balance: 6400 RWF. Fee paid: 350 RWF. Message from agent: 1. Financial Transaction Id: 14098463509.',
      '2024-05-26 02:10:34', '2024-05-26 02:10:27', '+250788110381', 'agent_withdrawal', 'parsed'),
 (10, '<#> Dear Customer, your MTN MoMo application one-time password is :2476.MTN MoMo does not recommend that you share or expose your one-time password with anyone. Be Vigilant.',
      '2024-05-26 13:17:31', '2024-05-26 13:17:23', '+250788110381', 'otp', 'skipped'),
 (11, 'Yello!Umaze kugura 2000Rwf(1GB)/30days igura 2,000 RWF',
      '2024-06-11 06:26:18', '2024-06-11 06:26:11', '+250788110381', 'bundle_notice', 'skipped'),
 -- sms 12 is INVENTED (the original payment that sms 13 reverses)
 (12, 'TxId: 90000000001. Your payment of 3000 RWF to Mediatrice UWAYISENGA (250788658286) has been completed at 2024-07-20 21:10:00. Fee was 0 RWF.',
      '2024-07-20 21:10:08', '2024-07-20 21:10:00', '+250788110383', 'payment', 'parsed'),
 (13, 'A reversal has been initiated for your transaction to Mediatrice UWAYISENGA (250788658286) with 3000 RWF.',
      '2024-07-20 21:24:12', '2024-07-20 21:24:04', '+250788110383', 'reversal', 'parsed'),
 (14, '*143*R*Y''ello, the transaction with amount 14200 RWF for ESICIA LTD with message: 1734874172692585358074144 failed at 2024-09-21 15:49:01 .Please Contact MobileMoney HelpLine for Assistance.Thank you for using MTN MobileMoney.*EN#',
      '2024-09-21 15:49:09', '2024-09-21 15:49:01', '+250788110383', 'payment', 'parsed'),
 (15, 'You have transferred 50000 RWF to Linda Green (250795963036) from your mobile money account 20077201001 imbank.bank at 2024-10-23 09:59:01. Your new balance:  . Message from sender: . Message to receiver: . Financial Transaction Id: 16400028923.',
      '2024-10-23 09:59:07', '2024-10-23 09:59:01', '+250788110383', 'bank_transfer', 'parsed');

-- ---- transactions (13 rows) ----
-- Insert the original payment (10) BEFORE the reversal (11) that points to it.
INSERT INTO transactions
 (transaction_id, sms_id, mtn_tx_ref, category_id, amount, fee, balance_after, currency, transaction_datetime, token, status, reversed_transaction_id) VALUES
 (1,  1,  '76662021700', 1,  2000.00,  0.00,   2000.00,  'RWF', '2024-05-10 16:30:51', NULL, 'completed', NULL),
 (2,  2,  '73214484437', 4,  1000.00,  0.00,   1000.00,  'RWF', '2024-05-10 16:31:39', NULL, 'completed', NULL),
 (3,  3,  '51732411227', 4,  600.00,   0.00,   400.00,   'RWF', '2024-05-10 21:32:32', NULL, 'completed', NULL),
 (4,  4,  NULL,          3,  40000.00, 0.00,   40400.00, 'RWF', '2024-05-11 18:43:49', NULL, 'completed', NULL),
 (5,  5,  NULL,          2,  10000.00, 100.00, 28300.00, 'RWF', '2024-05-11 20:34:47', NULL, 'completed', NULL),
 (6,  6,  '13913173274', 5,  2000.00,  0.00,   25280.00, 'RWF', '2024-05-12 11:41:28', NULL, 'completed', NULL),
 (7,  7,  '43668074924', 1,  25000.00, 0.00,   29060.00, 'RWF', '2024-05-14 20:57:36', NULL, 'completed', NULL),
 (8,  8,  '13947831685', 9,  25000.00, 0.00,   4060.00,  'RWF', '2024-05-14 21:01:00', NULL, 'completed', NULL),
 (9,  9,  '14098463509', 7,  20000.00, 350.00, 6400.00,  'RWF', '2024-05-26 02:10:27', NULL, 'completed', NULL),
 (10, 12, '90000000001', 4,  3000.00,  0.00,   NULL,     'RWF', '2024-07-20 21:10:00', NULL, 'reversed',  NULL),
 (11, 13, NULL,          10, 3000.00,  0.00,   NULL,     'RWF', '2024-07-20 21:24:04', NULL, 'completed', 10),
 (12, 14, NULL,          4,  14200.00, 0.00,   NULL,     'RWF', '2024-09-21 15:49:01', NULL, 'failed',    NULL),
 (13, 15, '16400028923', 8,  50000.00, 0.00,   NULL,     'RWF', '2024-10-23 09:59:01', NULL, 'completed', NULL);

-- ---- transaction_participants (27 rows) ----
INSERT INTO transaction_participants (transaction_id, user_id, role) VALUES
 (1, 2,  'sender'),   (1, 1,  'receiver'),
 (2, 1,  'sender'),   (2, 3,  'receiver'),
 (3, 1,  'sender'),   (3, 5,  'receiver'),
 (4, 14, 'sender'),   (4, 1,  'receiver'),
 (5, 1,  'sender'),   (5, 4,  'receiver'),
 (6, 1,  'sender'),   (6, 8,  'receiver'),
 (7, 13, 'sender'),   (7, 1,  'receiver'),
 (8, 1,  'sender'),   (8, 9,  'receiver'),
 (9, 1,  'sender'),   (9, 6,  'agent'),
 (10, 1, 'sender'),   (10, 10, 'receiver'),
 (11, 10, 'sender'),  (11, 1, 'receiver'),
 (12, 1, 'sender'),   (12, 11, 'receiver'),
 (13, 1, 'sender'),   (13, 12, 'receiver'), (13, 14, 'bank');

-- ---- system_logs (7 rows) ----
INSERT INTO system_logs (sms_id, transaction_id, event_type, log_level, message) VALUES
 (10, NULL, 'SKIPPED_OTP',        'INFO', 'One-time password message ignored: not a transaction'),
 (11, NULL, 'SKIPPED_NOTICE',     'INFO', 'Bundle notice ignored: no money movement'),
 (7,  7,    'SHARED_PHONE',       'WARN', 'Phone *********013 is also linked to the name Jane Smith'),
 (9,  9,    'AGENT_WITHDRAWAL',   'INFO', 'Withdrawal through Agent Sophia parsed with fee 350 RWF'),
 (13, 11,   'REVERSAL_MATCHED',   'INFO', 'Reversal linked to transaction 10 by name, phone and amount'),
 (14, 12,   'TRANSACTION_FAILED', 'WARN', 'SMS says the payment to ESICIA LTD failed; status set to failed'),
 (15, 13,   'MISSING_BALANCE',    'WARN', 'New balance is empty in the SMS; balance_after set to NULL');
