# Week 3 – putting tables together

- **INNER JOIN**: only rows that match on both sides
- **LEFT JOIN**: everything from the left, NULL where the right has nothing. Use it to find customers who never ordered:

```sql
SELECT c.name
FROM customers c
LEFT JOIN orders o ON o.customer_id = c.id
WHERE o.id IS NULL;
```

- RIGHT JOIN: nobody uses it, flip the tables
- Self join: employee and manager are in the same table. Give two aliases.

Common mistake: a condition on the right table in WHERE silently turns the LEFT JOIN into an INNER one. Put it in the ON part.

Homework: exercises 3.2 to 3.9, submit by Sunday 11 pm.
