\set rid random(1, 1000000)
UPDATE bgw_test SET n = n + 1 WHERE id = :rid;