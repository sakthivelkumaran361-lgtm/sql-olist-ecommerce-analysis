-- Q1: How many orders fall into each order status category, and which statuses dominate?
-- Insight: 'delivered' accounts for the vast majority of orders, confirming a high fulfilment rate.
SELECT  o.order_status,  
        COUNT(o.order_status) AS Order_Count
FROM orders o
GROUP BY o.order_status
ORDER BY Order_Count DESC;


-- Q2: What are the top 10 product categories by number of items sold?
-- Insight: bed_bath_table and health_beauty are among the highest-volume categories on the platform.
SELECT  p.product_category_name, 
        COUNT(*) AS Items_Sold
FROM products p 
INNER JOIN order_items o ON p.product_id = o.product_id
WHERE p.product_category_name IS NOT NULL
GROUP BY p.product_category_name
ORDER BY Items_Sold DESC
LIMIT 10;


-- Q3: What's the average freight value per order, and how does it compare to average price?
-- Methodology note: used SUM(freight)/SUM(price) rather than AVG(ratio) per order — this weights
-- the result by actual spend rather than treating small and large orders equally.
SELECT  ROUND(AVG(oi.price),2) AS Avg_price, 
        ROUND(AVG(oi.freight_value),2) AS Avg_freight,
        ROUND((SUM(oi.freight_value) / SUM(oi.price) * 100),2) AS Freight_As_Pct_Of_Price
FROM order_items oi;


-- Q4: Which Brazilian states have the most customers?
-- Insight: São Paulo (SP) dominates, consistent with it being Brazil's most populous state.
SELECT  c.customer_state, COUNT(c.customer_id) AS customer_count
FROM customers c
GROUP BY c.customer_state
ORDER BY customer_count DESC
LIMIT 10;



-- Q5: For each product category, what's the total revenue generated?
-- Insight: revenue leaders mirror the highest-volume categories from Q2, suggesting volume
-- (not price per item) is the main revenue driver on this platform.
SELECT  p.product_category_name, 
        ROUND(SUM(oi.price),2) AS Total_Revenue
FROM products p 
INNER JOIN order_items oi ON p.product_id = oi.product_id
GROUP BY p.product_category_name
ORDER BY Total_Revenue DESC
LIMIT 10;

-- Q6: Which sellers have generated the most total revenue, and where are they based?
SELECT  s.seller_id, s.seller_city, 
        s.seller_state, 
        ROUND(SUM(oi.price),2) AS Total_Revenue
FROM sellers s 
INNER JOIN order_items oi ON s.seller_id = oi.seller_id
GROUP BY s.seller_id, s.seller_city, s.seller_state
ORDER BY Total_Revenue DESC
LIMIT 10;



-- Q7: What's the total revenue generated per customer state? (3-table JOIN: customers -> orders -> order_items)
-- Insight: revenue distribution by state closely tracks customer count from Q4, with SP leading on both metrics.
SELECT  c.customer_state, 
        ROUND(SUM(oi.price),2) AS Total_Revenue
FROM orders o
INNER JOIN customers c ON o.customer_id = c.customer_id
INNER JOIN order_items oi ON o.order_id = oi.order_id
GROUP BY c.customer_state
ORDER BY Total_Revenue DESC
LIMIT 10;


-- Q8: Which payment type is used most often, and what's the average payment value for each?
-- Insight: credit_card dominates by usage, reflecting strong card adoption in Brazilian e-commerce.
SELECT  p.payment_type, 
        COUNT(p.payment_type) AS Usage_Count,
        ROUND(AVG(p.payment_value),2) AS Avg_Payment_Value
FROM payments p
GROUP BY p.payment_type
ORDER BY Usage_Count DESC;



-- Q9: Categorise every order by delivery performance (Early / On Time / Late vs estimated date).
-- Note: dates stored as text were CAST to DATE for accurate comparison. 'Unknown' captures
-- orders with no delivery date (cancelled/undelivered orders).
-- Insight: 'Early' dominates, suggesting Olist builds buffer into its delivery estimates.
SELECT 
    CASE   
        WHEN CAST(o.order_delivered_customer_date AS DATE) < CAST(o.order_estimated_delivery_date AS DATE) THEN 'Early'
        WHEN CAST(o.order_delivered_customer_date AS DATE) = CAST(o.order_estimated_delivery_date AS DATE) THEN 'On Time'
        WHEN CAST(o.order_delivered_customer_date AS DATE) > CAST(o.order_estimated_delivery_date AS DATE) THEN 'Late' 
        ELSE 'Unknown'
    END AS Delivery_Status,
    COUNT(o.order_id) AS Order_Count
FROM orders o
GROUP BY Delivery_Status
ORDER BY Order_Count DESC;


-- Q10: Bucket orders by payment instalment count (Single / Short / Long), with count and avg value per bucket.
-- Insight: Single Payment dominates by volume, but Long Instalment orders show a notably higher
-- average payment value -- consistent with customers splitting larger purchases into more payments.
SELECT 
    CASE 
        WHEN p.payment_installments = 1 THEN 'Single Payment'
        WHEN p.payment_installments BETWEEN 2 AND 6 THEN 'Short Instalment'
        WHEN p.payment_installments >= 7 THEN 'Long Instalment'
        ELSE 'Unknown'
    END AS Instalment_Bucket,
    COUNT(p.order_id) AS Order_Count, 
    ROUND(AVG(p.payment_value),2) AS Avg_Payment_Value
FROM payments p 
GROUP BY Instalment_Bucket
ORDER BY Order_Count DESC;

 

-- Q11: For each product category, split total revenue by credit card vs other payment types.
-- Methodology note: payments was pre-aggregated to one row per order (flagging credit card usage)
-- before joining, to avoid row duplication from orders with multiple payment records.
-- Insight: credit card revenue dominates across nearly all top categories, consistent with Q8's
-- finding on overall payment type usage.
WITH order_payment_type AS (
    SELECT order_id,
           MAX(CASE WHEN payment_type = 'credit_card' THEN 1 ELSE 0 END) AS used_credit_card
    FROM payments
    GROUP BY order_id
)
SELECT 
    prd.product_category_name AS category_name,
    ROUND(SUM(CASE WHEN opt.used_credit_card = 1 THEN oi.price ELSE 0 END), 2) AS Credit_Card_Revenue,
    ROUND(SUM(CASE WHEN opt.used_credit_card = 0 THEN oi.price ELSE 0 END), 2) AS Other_Payment_Revenue
FROM order_items oi
INNER JOIN products prd ON oi.product_id = prd.product_id
INNER JOIN order_payment_type opt ON oi.order_id = opt.order_id
GROUP BY category_name
ORDER BY (Credit_Card_Revenue + Other_Payment_Revenue) DESC
LIMIT 10;



-- Q12: Which customer states have an average order value above the overall average across all states?
-- Methodology note: "order value" was calculated as total revenue PER ORDER first (summing line
-- items), then averaged per state -- not a direct average of individual line-item prices, which
-- would understate true order value.
WITH order_totals AS (
    SELECT o.order_id, c.customer_state, SUM(oi.price) AS Order_Total
    FROM order_items oi
    INNER JOIN orders o ON oi.order_id = o.order_id
    INNER JOIN customers c ON o.customer_id = c.customer_id
    GROUP BY o.order_id, c.customer_state
),
avg_per_state AS (
    SELECT customer_state, ROUND(AVG(Order_Total), 2) AS Avg_Order_Value
    FROM order_totals
    GROUP BY customer_state
)
SELECT customer_state, Avg_Order_Value
FROM avg_per_state
WHERE Avg_Order_Value > (SELECT AVG(Avg_Order_Value) FROM avg_per_state)
ORDER BY Avg_Order_Value DESC;

-- Q13: Which sellers have total revenue exceeding the average total revenue across all sellers?
WITH Total_Revenue_per_seller AS (
        SELECT s.seller_id, s.seller_city, s.seller_state, ROUND(SUM(oi.price),2) AS Total_Revenue
        FROM sellers s 
        INNER JOIN order_items oi ON s.seller_id = oi.seller_id
        GROUP BY s.seller_id, s.seller_city, s.seller_state
)
SELECT 
        seller_id, 
        seller_city, 
        seller_state, 
        Total_Revenue
FROM Total_Revenue_per_seller
WHERE Total_Revenue > (SELECT AVG(Total_Revenue) FROM Total_Revenue_per_seller)
ORDER BY Total_Revenue DESC;



-- Q14: Which product categories have an average freight value above the overall average freight value?
-- Methodology note: filtered out both NULL and empty-string ('') product_category_name values --
-- the raw data contained both representations of "missing category."
WITH avg_freight_per_cat AS (
    SELECT p.product_category_name, ROUND(AVG(oi.freight_value), 2) AS Avg_Freight_Value
    FROM products p 
    INNER JOIN order_items oi ON p.product_id = oi.product_id 
    WHERE p.product_category_name IS NOT NULL 
      AND p.product_category_name != ''
    GROUP BY p.product_category_name
),
overall_avg AS (
    SELECT ROUND(AVG(Avg_Freight_Value), 2) AS Overall_Avg_Freight
    FROM avg_freight_per_cat
)
SELECT product_category_name, Avg_Freight_Value
FROM avg_freight_per_cat, overall_avg
WHERE Avg_Freight_Value > Overall_Avg_Freight
ORDER BY Avg_Freight_Value DESC;



-- Q15: Find the top 3 best-selling products (by revenue) within each product category.
-- Methodology note: filtered NULL/empty-string categories before ranking, so the NULL group
-- didn't appear as a false "top category."
WITH total_revenue_per_product AS (
    SELECT p.product_id, p.product_category_name, ROUND(SUM(oi.price), 2) AS Total_Revenue
    FROM products p 
    INNER JOIN order_items oi ON p.product_id = oi.product_id
    WHERE p.product_category_name IS NOT NULL 
      AND p.product_category_name != ''
    GROUP BY p.product_id, p.product_category_name
),
Ranking AS (
    SELECT product_id, product_category_name, Total_Revenue,
           RANK() OVER(PARTITION BY product_category_name ORDER BY Total_Revenue DESC) AS Rank_In_Category
    FROM total_revenue_per_product
)
SELECT Ranking.product_category_name,
       Ranking.product_id,
       Ranking.Total_Revenue,
       Ranking.Rank_In_Category
FROM Ranking
WHERE Rank_In_Category <= 3;



-- Q16: Rank sellers by total revenue, showing each seller alongside the revenue of the seller
-- ranked immediately above them, to see the gap between consecutive sellers.
-- Note: top-ranked seller shows NULL for Prev_Seller_Revenue/Revenue_Gap -- no seller ranks above them.
WITH Total_Revenue_by_sellers AS (
SELECT  s.seller_id,
        ROUND(SUM(oi.price),2) AS Total_revenue
FROM sellers s 
INNER JOIN order_items oi ON s.seller_id = oi.seller_id
GROUP BY s.seller_id
)
SELECT  seller_id,
        Total_revenue,
        RANK() OVER(ORDER BY Total_revenue DESC) AS Revenue_Rank,
        LAG(Total_revenue,1) OVER(ORDER BY Total_revenue DESC) AS Prev_Seller_Revenue,
        ROUND(Total_revenue - LAG(Total_revenue,1) OVER(ORDER BY Total_revenue DESC),2) AS Revenue_Gap
FROM Total_Revenue_by_sellers;
        

-- Q17: For each customer state, calculate a running total of orders over time (ordered by purchase date).
-- Note: order_purchase_timestamp stored as text; CAST to DATE for accurate chronological ordering.
SELECT 
        c.customer_state,
        CAST(o.order_purchase_timestamp AS DATE) AS order_purchase_timestamp,
        COUNT(CAST(o.order_purchase_timestamp AS DATE))
        OVER(PARTITION BY c.customer_state ORDER BY CAST(o.order_purchase_timestamp AS DATE)) AS Running_Order_Count
FROM customers c 
INNER JOIN orders o ON c.customer_id = o.customer_id;



-- Q18 (FLAGSHIP): Does a late carrier handoff (after shipping_limit_date) increase the risk
-- of a late delivery to the customer?
--
-- Approach: 4-CTE pipeline --
--   1. Statu_of_handoff: classify each order's carrier handoff as Late/On-time
--   2. status_of_delivery: classify each order's final delivery as Early/On Time/Late
--   3. counts_per_combo: count orders for each handoff x delivery combination
--   4. totals_per_handoff: total orders per handoff status (denominator for %)
-- Final query joins (3) and (4) to express each combination as a percentage WITHIN its
-- handoff group, not as a % of the grand total.
--
-- RESULT: Late Handoff orders are late to the customer 25.52% of the time, vs only 5.25%
-- for On-time Handoff orders -- roughly a 5x higher delivery risk.
--
-- INTERPRETATION: This is a strong correlation, not proven causation -- a third factor
-- (e.g. specific sellers or regions with weaker logistics overall) could drive both late
-- handoff and late delivery simultaneously. Even so, the relationship is strong enough to
-- be operationally actionable.
--
-- RECOMMENDATION: Flag orders at risk of missing shipping_limit_date for proactive seller
-- follow-up, since this is the single clearest lever available to reduce late deliveries.
WITH Statu_of_handoff AS (
    SELECT 
        CASE
            WHEN CAST(o.order_delivered_carrier_date AS DATE) > CAST(oi.shipping_limit_date AS DATE) THEN 'Late Handoff'
            ELSE 'On-time Handoff'
        END AS Handoff_status,
        CAST(o.order_delivered_customer_date AS DATE) AS order_delivered_customer_date,
        CAST(o.order_estimated_delivery_date AS DATE) AS order_estimated_delivery_date
    FROM order_items oi
    INNER JOIN orders o ON oi.order_id = o.order_id
),
status_of_delivery AS (
    SELECT
        Handoff_status,
        CASE   
            WHEN order_delivered_customer_date < order_estimated_delivery_date THEN 'Early'
            WHEN order_delivered_customer_date = order_estimated_delivery_date THEN 'On Time'
            WHEN order_delivered_customer_date > order_estimated_delivery_date THEN 'Late' 
            ELSE 'Unknown'
        END AS delivery_status
    FROM Statu_of_handoff
),
counts_per_combo AS (
    SELECT Handoff_status, delivery_status, COUNT(*) AS Order_Count
    FROM status_of_delivery
    GROUP BY Handoff_status, delivery_status
),
totals_per_handoff AS (
    SELECT Handoff_status, COUNT(*) AS Handoff_Total
    FROM status_of_delivery
    GROUP BY Handoff_status
)
SELECT 
    c.Handoff_status,
    c.delivery_status,
    c.Order_Count,
    t.Handoff_Total,
    ROUND(c.Order_Count * 100 / t.Handoff_Total, 2) AS Pct_Within_Handoff
FROM counts_per_combo c
JOIN totals_per_handoff t ON c.Handoff_status = t.Handoff_status
ORDER BY c.Handoff_status, c.Order_Count DESC;



















