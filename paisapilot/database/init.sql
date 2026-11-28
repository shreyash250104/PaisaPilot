CREATE DATABASE IF NOT EXISTS paisapilot;
USE paisapilot;

CREATE TABLE users (
  id INT AUTO_INCREMENT PRIMARY KEY,
  name VARCHAR(100) NOT NULL,
  email VARCHAR(150) NOT NULL UNIQUE,
  password_hash VARCHAR(255) NOT NULL,
  is_admin BOOLEAN NOT NULL DEFAULT 0,
  created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE accounts (
  id INT AUTO_INCREMENT PRIMARY KEY,
  user_id INT NOT NULL,
  name VARCHAR(100) NOT NULL,
  type ENUM('cash','bank','upi') NOT NULL,
  balance DECIMAL(12,2) DEFAULT 0,
  FOREIGN KEY (user_id) REFERENCES users(id)
);

CREATE TABLE categories (
  id INT AUTO_INCREMENT PRIMARY KEY,
  name VARCHAR(60) NOT NULL UNIQUE
);

CREATE TABLE transactions (
  id INT AUTO_INCREMENT PRIMARY KEY,
  user_id INT NOT NULL,
  account_id INT NOT NULL,
  category_id INT,
  amount DECIMAL(12,2) NOT NULL,
  type ENUM('income','expense') NOT NULL,
  description VARCHAR(255),
  txn_date DATE NOT NULL,
  created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  FOREIGN KEY (user_id) REFERENCES users(id),
  FOREIGN KEY (account_id) REFERENCES accounts(id),
  FOREIGN KEY (category_id) REFERENCES categories(id),
  INDEX idx_user_date (user_id, txn_date),
  INDEX idx_txn_account (account_id)
);

INSERT INTO categories (name) VALUES
('Food'),('Travel'),('Bills'),('Shopping'),('Health'),('Salary'),('Other');

CREATE TABLE budgets (
  id INT AUTO_INCREMENT PRIMARY KEY,
  user_id INT NOT NULL,
  category_id INT NOT NULL,
  month_year CHAR(7) NOT NULL,
  limit_amount DECIMAL(12,2) NOT NULL,
  FOREIGN KEY (user_id) REFERENCES users(id),
  FOREIGN KEY (category_id) REFERENCES categories(id),
  UNIQUE KEY uq_budget (user_id, category_id, month_year)
);

CREATE TABLE budget_alerts (
  id INT AUTO_INCREMENT PRIMARY KEY,
  user_id INT NOT NULL,
  budget_id INT NOT NULL,
  level TINYINT NOT NULL,
  is_read BOOLEAN DEFAULT 0,
  created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  FOREIGN KEY (user_id) REFERENCES users(id),
  FOREIGN KEY (budget_id) REFERENCES budgets(id) ON DELETE CASCADE
);

CREATE TABLE savings_goals (
  id INT AUTO_INCREMENT PRIMARY KEY,
  user_id INT NOT NULL,
  title VARCHAR(100) NOT NULL,
  target_amount DECIMAL(12,2) NOT NULL,
  saved_amount DECIMAL(12,2) NOT NULL DEFAULT 0,
  target_date DATE NULL,
  FOREIGN KEY (user_id) REFERENCES users(id)
);

CREATE TABLE recurring_bills (
  id INT AUTO_INCREMENT PRIMARY KEY,
  user_id INT NOT NULL,
  category_id INT NULL,
  title VARCHAR(100) NOT NULL,
  amount DECIMAL(12,2) NOT NULL,
  due_day TINYINT NOT NULL,
  is_active BOOLEAN NOT NULL DEFAULT 1,
  FOREIGN KEY (user_id) REFERENCES users(id),
  FOREIGN KEY (category_id) REFERENCES categories(id)
);

CREATE TABLE audit_log (
  id INT AUTO_INCREMENT PRIMARY KEY,
  user_id INT NULL,
  action VARCHAR(50) NOT NULL,
  table_name VARCHAR(50) NOT NULL,
  record_id INT NULL,
  created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  FOREIGN KEY (user_id) REFERENCES users(id),
  INDEX idx_audit_created (created_at)
);

CREATE TABLE expense_groups (
  id INT AUTO_INCREMENT PRIMARY KEY,
  name VARCHAR(100) NOT NULL,
  created_by INT NOT NULL,
  created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  FOREIGN KEY (created_by) REFERENCES users(id)
);

CREATE TABLE group_members (
  group_id INT NOT NULL,
  user_id INT NOT NULL,
  joined_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (group_id, user_id),
  FOREIGN KEY (group_id) REFERENCES expense_groups(id),
  FOREIGN KEY (user_id) REFERENCES users(id)
);

CREATE TABLE shared_expenses (
  id INT AUTO_INCREMENT PRIMARY KEY,
  group_id INT NOT NULL,
  paid_by INT NOT NULL,
  amount DECIMAL(12,2) NOT NULL,
  description VARCHAR(255),
  split_type ENUM('equal','custom') NOT NULL,
  expense_date DATE NOT NULL,
  created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  FOREIGN KEY (group_id) REFERENCES expense_groups(id),
  FOREIGN KEY (paid_by) REFERENCES users(id)
);

CREATE TABLE expense_splits (
  id INT AUTO_INCREMENT PRIMARY KEY,
  expense_id INT NOT NULL,
  user_id INT NOT NULL,
  share_amount DECIMAL(12,2) NOT NULL,
  FOREIGN KEY (expense_id) REFERENCES shared_expenses(id) ON DELETE CASCADE,
  FOREIGN KEY (user_id) REFERENCES users(id),
  INDEX idx_split_expense (expense_id)
);

CREATE TABLE settlements (
  id INT AUTO_INCREMENT PRIMARY KEY,
  group_id INT NOT NULL,
  from_user INT NOT NULL,
  to_user INT NOT NULL,
  amount DECIMAL(12,2) NOT NULL,
  settled_on DATE NOT NULL,
  FOREIGN KEY (group_id) REFERENCES expense_groups(id),
  FOREIGN KEY (from_user) REFERENCES users(id),
  FOREIGN KEY (to_user) REFERENCES users(id),
  INDEX idx_settle_group (group_id)
);

CREATE OR REPLACE VIEW v_monthly_category_spend AS
SELECT user_id,
       DATE_FORMAT(txn_date, '%Y-%m') AS month_year,
       category_id,
       SUM(amount) AS total_spent
FROM transactions
WHERE type = 'expense'
GROUP BY user_id, DATE_FORMAT(txn_date, '%Y-%m'), category_id;

CREATE OR REPLACE VIEW v_monthly_totals AS
SELECT user_id,
       DATE_FORMAT(txn_date, '%Y-%m') AS month_year,
       SUM(CASE WHEN type = 'income'  THEN amount ELSE 0 END) AS income,
       SUM(CASE WHEN type = 'expense' THEN amount ELSE 0 END) AS expense
FROM transactions
GROUP BY user_id, DATE_FORMAT(txn_date, '%Y-%m');

DELIMITER //
CREATE TRIGGER trg_budget_alert
AFTER INSERT ON transactions
FOR EACH ROW
BEGIN
  DECLARE v_id INT DEFAULT NULL;
  DECLARE v_limit DECIMAL(12,2) DEFAULT 0;
  DECLARE v_spent DECIMAL(12,2) DEFAULT 0;
  IF NEW.type = 'expense' AND NEW.category_id IS NOT NULL THEN
    SELECT id, limit_amount INTO v_id, v_limit
      FROM budgets
     WHERE user_id = NEW.user_id AND category_id = NEW.category_id
       AND month_year = DATE_FORMAT(NEW.txn_date, '%Y-%m')
     LIMIT 1;
    IF v_id IS NOT NULL THEN
      SELECT COALESCE(SUM(amount), 0) INTO v_spent
        FROM transactions
       WHERE user_id = NEW.user_id AND category_id = NEW.category_id
         AND type = 'expense'
         AND DATE_FORMAT(txn_date, '%Y-%m') = DATE_FORMAT(NEW.txn_date, '%Y-%m');
      IF v_spent >= v_limit THEN
        IF NOT EXISTS (SELECT 1 FROM budget_alerts
                        WHERE budget_id = v_id AND level = 100) THEN
          INSERT INTO budget_alerts (user_id, budget_id, level)
          VALUES (NEW.user_id, v_id, 100);
        END IF;
      ELSEIF v_spent >= 0.8 * v_limit THEN
        IF NOT EXISTS (SELECT 1 FROM budget_alerts
                        WHERE budget_id = v_id AND level = 80) THEN
          INSERT INTO budget_alerts (user_id, budget_id, level)
          VALUES (NEW.user_id, v_id, 80);
        END IF;
      END IF;
    END IF;
  END IF;
END//

CREATE TRIGGER trg_audit_txn_update AFTER UPDATE ON transactions
FOR EACH ROW
BEGIN
  INSERT INTO audit_log (user_id, action, table_name, record_id)
  VALUES (NEW.user_id, 'UPDATE', 'transactions', NEW.id);
END//

CREATE TRIGGER trg_audit_txn_delete AFTER DELETE ON transactions
FOR EACH ROW
BEGIN
  INSERT INTO audit_log (user_id, action, table_name, record_id)
  VALUES (OLD.user_id, 'DELETE', 'transactions', OLD.id);
END//
DELIMITER ;