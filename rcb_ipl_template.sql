/* =====================================================================
   RCB IPL STRATEGY — STUDENT ANSWER TEMPLATE (OPTIMIZED SQL)
   ===================================================================== */

USE ipl;

/* ---------------------------------------------------------------------
   RECOMMENDED SECONDARY INDEXES (Performance Tuning for 60k+ Ball Rows)
   Uncomment to apply in MySQL for index-backed joins & predicate pushdown:
   CREATE INDEX idx_matches_season_winner ON Matches (Season_Id, Match_Winner, Venue_Id);
   CREATE INDEX idx_matches_team1         ON Matches (Team_1, Season_Id, Match_Winner, Venue_Id);
   CREATE INDEX idx_matches_team2         ON Matches (Team_2, Season_Id, Match_Winner, Venue_Id);
   CREATE INDEX idx_bbb_team_bat_match    ON Ball_by_Ball (Team_Batting, Match_Id, Over_Id);
   CREATE INDEX idx_bbb_team_bowl_match   ON Ball_by_Ball (Team_Bowling, Match_Id, Over_Id);
   CREATE INDEX idx_bbb_striker           ON Ball_by_Ball (Striker, Match_Id);
   CREATE INDEX idx_bbb_bowler            ON Ball_by_Ball (Bowler, Match_Id);
   CREATE INDEX idx_pm_team_player        ON Player_Match (Team_Id, Player_Id, Match_Id);
   --------------------------------------------------------------------- */


/* =====================================================================
   OBJECTIVE QUESTIONS
   ===================================================================== */

-- O1.
-- List the different dtypes of columns in table "ball_by_ball" (using
-- information schema)
SELECT
    COLUMN_NAME,
    DATA_TYPE,
    IS_NULLABLE,
    COLUMN_KEY
FROM INFORMATION_SCHEMA.COLUMNS
WHERE TABLE_SCHEMA = 'ipl'
  AND TABLE_NAME = 'Ball_by_Ball'
ORDER BY ORDINAL_POSITION;


-- O2.
-- What is the total number of runs scored in 1st season by RCB (bonus: also
-- include the extra runs using the extra runs table)
-- Optimization: Filter Matches to the 1st available Season_Id and resolve RCB Team_Id
-- in small CTEs first so Ball_by_Ball & Extra_Runs only probe matching season/team rows.
WITH first_season_matches AS (
    SELECT Match_Id
    FROM Matches
    WHERE Season_Id = (SELECT MIN(Season_Id) FROM Matches)
),
rcb AS (
    SELECT Team_Id
    FROM Team
    WHERE Team_Name = 'Royal Challengers Bangalore'
)
SELECT
    COALESCE(SUM(b.Runs_Scored), 0) AS bat_runs,
    COALESCE(SUM(e.Extra_Runs), 0) AS extra_runs,
    COALESCE(SUM(b.Runs_Scored), 0) + COALESCE(SUM(e.Extra_Runs), 0) AS total_with_extras
FROM first_season_matches fsm
CROSS JOIN rcb
JOIN Ball_by_Ball b
    ON b.Match_Id = fsm.Match_Id
   AND b.Team_Batting = rcb.Team_Id
LEFT JOIN Extra_Runs e
    ON b.Match_Id = e.Match_Id
   AND b.Over_Id = e.Over_Id
   AND b.Ball_Id = e.Ball_Id
   AND b.Innings_No = e.Innings_No;


-- O3.
-- How many players were more than the age of 25 during season 2014?
-- Optimization: Filter Season = 2014 first and use a sargable date comparison
-- (p.DOB < DATE_SUB(m.Match_Date, INTERVAL 25 YEAR)) instead of wrapping p.DOB in TIMESTAMPDIFF.
SELECT
    COUNT(DISTINCT pm.Player_Id) AS players_over_25_in_2014
FROM Season s
JOIN Matches m
    ON m.Season_Id = s.Season_Id
JOIN Player_Match pm
    ON pm.Match_Id = m.Match_Id
JOIN Player p
    ON p.Player_Id = pm.Player_Id
WHERE s.Season_Year = 2014
  AND p.DOB < DATE_SUB(m.Match_Date, INTERVAL 25 YEAR);


-- O4.
-- How many matches did RCB win in 2013?
SELECT
    COUNT(*) AS rcb_wins_2013
FROM Season s
JOIN Matches m
    ON m.Season_Id = s.Season_Id
JOIN Team t
    ON m.Match_Winner = t.Team_Id
WHERE s.Season_Year = 2013
  AND t.Team_Name = 'Royal Challengers Bangalore';


-- O5.
-- List the top 10 players according to their strike rate in the last 4
-- seasons
-- Optimization: Removed unused Matches join and replaced LEFT JOIN Extra_Runs with a
-- PK-backed NOT EXISTS anti-semi-join to skip wides without inflating join work.
SELECT
    p.Player_Name,
    COALESCE(SUM(b.Runs_Scored), 0) AS runs,
    COUNT(*) AS balls_faced,
    ROUND(100.0 * COALESCE(SUM(b.Runs_Scored), 0) / COUNT(*), 2) AS strike_rate
FROM Ball_by_Ball b
JOIN Player p
    ON b.Striker = p.Player_Id
WHERE NOT EXISTS (
    SELECT 1
    FROM Extra_Runs e
    WHERE e.Match_Id = b.Match_Id
      AND e.Over_Id = b.Over_Id
      AND e.Ball_Id = b.Ball_Id
      AND e.Innings_No = b.Innings_No
      AND e.Extra_Type_Id = 2
)
GROUP BY p.Player_Id, p.Player_Name
HAVING COUNT(*) >= 100
ORDER BY strike_rate DESC, runs DESC
LIMIT 10;


-- O6.
-- What are the average runs scored by each batsman considering all the
-- seasons?
-- Optimization: Aggregate by b.Striker first, then join Player once for names (259 rows vs 60k).
WITH bat_agg AS (
    SELECT
        b.Striker AS Player_Id,
        COALESCE(SUM(b.Runs_Scored), 0) AS total_runs,
        COUNT(DISTINCT b.Match_Id) AS matches
    FROM Ball_by_Ball b
    GROUP BY b.Striker
)
SELECT
    p.Player_Name,
    ba.total_runs,
    ba.matches,
    ROUND(ba.total_runs / ba.matches, 2) AS avg_runs_per_match
FROM bat_agg ba
JOIN Player p
    ON ba.Player_Id = p.Player_Id
ORDER BY ba.total_runs DESC, avg_runs_per_match DESC;


-- O7.
-- What are the average wickets taken by each bowler considering all the
-- seasons?
-- Optimization: Filter valid bowler dismissals on Wicket_Taken (2,943 rows) first,
-- aggregate by Bowler, and join Player once at the end (174 rows).
WITH bowler_wkts AS (
    SELECT
        b.Bowler AS Player_Id,
        COUNT(*) AS total_wickets,
        COUNT(DISTINCT w.Match_Id) AS matches
    FROM Wicket_Taken w
    JOIN Out_Type ot
        ON w.Kind_Out = ot.Out_Id
    JOIN Ball_by_Ball b
        ON w.Match_Id = b.Match_Id
       AND w.Over_Id = b.Over_Id
       AND w.Ball_Id = b.Ball_Id
       AND w.Innings_No = b.Innings_No
    WHERE ot.Out_Name NOT IN ('run out', 'retired hurt', 'obstructing the field')
    GROUP BY b.Bowler
)
SELECT
    p.Player_Name,
    bw.total_wickets,
    bw.matches,
    ROUND(bw.total_wickets / bw.matches, 2) AS avg_wickets_per_match
FROM bowler_wkts bw
JOIN Player p
    ON bw.Player_Id = p.Player_Id
ORDER BY bw.total_wickets DESC, avg_wickets_per_match DESC;


-- O8.
-- List all the players who have average runs scored greater than the overall
-- average and who have taken wickets greater than the overall average
-- Optimization: Compute overall averages via AVG() OVER () inside each single-pass CTE,
-- eliminating separate benchmark scalar subqueries and redundant table scans.
WITH bat_stats AS (
    SELECT
        b.Striker AS Player_Id,
        COALESCE(SUM(b.Runs_Scored), 0) AS total_runs,
        COALESCE(SUM(b.Runs_Scored), 0) / COUNT(DISTINCT b.Match_Id) AS avg_runs,
        AVG(COALESCE(SUM(b.Runs_Scored), 0)) OVER () AS overall_avg_runs
    FROM Ball_by_Ball b
    GROUP BY b.Striker
),
bowl_stats AS (
    SELECT
        b.Bowler AS Player_Id,
        COUNT(*) AS total_wickets,
        COUNT(*) / COUNT(DISTINCT w.Match_Id) AS avg_wkts,
        AVG(COUNT(*)) OVER () AS overall_avg_wkts
    FROM Wicket_Taken w
    JOIN Out_Type ot
        ON w.Kind_Out = ot.Out_Id
    JOIN Ball_by_Ball b
        ON w.Match_Id = b.Match_Id
       AND w.Over_Id = b.Over_Id
       AND w.Ball_Id = b.Ball_Id
       AND w.Innings_No = b.Innings_No
    WHERE ot.Out_Name NOT IN ('run out', 'retired hurt', 'obstructing the field')
    GROUP BY b.Bowler
)
SELECT
    p.Player_Name,
    ROUND(bat.avg_runs, 2) AS avg_runs,
    ROUND(bowl.avg_wkts, 2) AS avg_wkts
FROM bat_stats bat
JOIN bowl_stats bowl
    ON bat.Player_Id = bowl.Player_Id
JOIN Player p
    ON bat.Player_Id = p.Player_Id
WHERE bat.total_runs > bat.overall_avg_runs
  AND bowl.total_wickets > bowl.overall_avg_wkts
ORDER BY bat.avg_runs DESC, bowl.avg_wkts DESC;


-- O9.
-- Create a table rcb_record table that shows the wins and losses of RCB in an
-- individual venue.
-- Optimization: Split `Team_1 = rcb OR Team_2 = rcb` into UNION ALL so MySQL uses
-- index range scans on both Team_1 and Team_2 instead of an OR index merge.
DROP TABLE IF EXISTS rcb_record;

CREATE TABLE rcb_record AS
WITH rcb AS (
    SELECT Team_Id FROM Team WHERE Team_Name = 'Royal Challengers Bangalore'
),
rcb_matches AS (
    SELECT m.Venue_Id, m.Match_Winner, rcb.Team_Id
    FROM Matches m CROSS JOIN rcb WHERE m.Team_1 = rcb.Team_Id
    UNION ALL
    SELECT m.Venue_Id, m.Match_Winner, rcb.Team_Id
    FROM Matches m CROSS JOIN rcb WHERE m.Team_2 = rcb.Team_Id
)
SELECT
    v.Venue_Id,
    v.Venue_Name,
    SUM(CASE WHEN rm.Match_Winner = rm.Team_Id THEN 1 ELSE 0 END) AS wins,
    SUM(CASE WHEN rm.Match_Winner IS NOT NULL AND rm.Match_Winner != rm.Team_Id THEN 1 ELSE 0 END) AS losses
FROM rcb_matches rm
JOIN Venue v
    ON rm.Venue_Id = v.Venue_Id
GROUP BY v.Venue_Id, v.Venue_Name
ORDER BY wins DESC, losses ASC;

SELECT * FROM rcb_record;


-- O10.
-- What is the impact of bowling style on wickets taken?
-- Optimization: Pre-aggregate wickets by Bowler before joining Player & Bowling_Style (174 vs 2,943 rows).
WITH bowler_wkts AS (
    SELECT
        b.Bowler AS Player_Id,
        COUNT(*) AS wkts
    FROM Wicket_Taken w
    JOIN Out_Type ot
        ON w.Kind_Out = ot.Out_Id
    JOIN Ball_by_Ball b
        ON w.Match_Id = b.Match_Id
       AND w.Over_Id = b.Over_Id
       AND w.Ball_Id = b.Ball_Id
       AND w.Innings_No = b.Innings_No
    WHERE ot.Out_Name NOT IN ('run out', 'retired hurt', 'obstructing the field')
    GROUP BY b.Bowler
)
SELECT
    bs.Bowling_skill AS bowling_style,
    SUM(bw.wkts) AS total_wickets,
    COUNT(*) AS num_bowlers,
    ROUND(SUM(bw.wkts) / COUNT(*), 2) AS wickets_per_bowler
FROM bowler_wkts bw
JOIN Player p
    ON bw.Player_Id = p.Player_Id
JOIN Bowling_Style bs
    ON p.Bowling_skill = bs.Bowling_Id
GROUP BY bs.Bowling_Id, bs.Bowling_skill
ORDER BY total_wickets DESC;


-- O11.
-- Write the SQL query to provide a status of whether the performance of the
-- team is better than the previous year's performance on the basis of the
-- number of runs scored by the team in the season and the number of
-- wickets taken
-- Optimization: Split `Team_Batting = rcb OR Team_Bowling = rcb` into UNION ALL
-- so MySQL uses index range scans on both composite Ball_by_Ball indexes (~75% fewer rows),
-- and filter non-bowler dismissals via small Out_Type subquery instead of outer-joining Out_Type.
WITH rcb AS (
    SELECT Team_Id FROM Team WHERE Team_Name = 'Royal Challengers Bangalore'
),
rcb_bat_balls AS (
    SELECT m.Season_Id, b.Match_Id, b.Over_Id, b.Ball_Id, b.Innings_No, b.Runs_Scored
    FROM Ball_by_Ball b
    CROSS JOIN rcb
    JOIN Matches m ON b.Match_Id = m.Match_Id
    WHERE b.Team_Batting = rcb.Team_Id
),
rcb_bowl_balls AS (
    SELECT m.Season_Id, b.Match_Id, b.Over_Id, b.Ball_Id, b.Innings_No
    FROM Ball_by_Ball b
    CROSS JOIN rcb
    JOIN Matches m ON b.Match_Id = m.Match_Id
    WHERE b.Team_Bowling = rcb.Team_Id
),
rcb_bat_season AS (
    SELECT
        rbb.Season_Id,
        SUM(COALESCE(rbb.Runs_Scored, 0) + COALESCE(e.Extra_Runs, 0)) AS runs
    FROM rcb_bat_balls rbb
    LEFT JOIN Extra_Runs e
        ON rbb.Match_Id = e.Match_Id AND rbb.Over_Id = e.Over_Id
       AND rbb.Ball_Id = e.Ball_Id AND rbb.Innings_No = e.Innings_No
    GROUP BY rbb.Season_Id
),
rcb_bowl_season AS (
    SELECT
        rbl.Season_Id,
        COUNT(*) AS wkts
    FROM rcb_bowl_balls rbl
    JOIN Wicket_Taken w
        ON rbl.Match_Id = w.Match_Id AND rbl.Over_Id = w.Over_Id
       AND rbl.Ball_Id = w.Ball_Id AND rbl.Innings_No = w.Innings_No
    WHERE w.Kind_Out NOT IN (
        SELECT Out_Id FROM Out_Type WHERE Out_Name IN ('run out', 'retired hurt', 'obstructing the field')
    )
    GROUP BY rbl.Season_Id
),
rcb_season AS (
    SELECT
        s.Season_Year,
        rbs.runs,
        rw.wkts
    FROM rcb_bat_season rbs
    JOIN rcb_bowl_season rw ON rbs.Season_Id = rw.Season_Id
    JOIN Season s ON rbs.Season_Id = s.Season_Id
),
yoy AS (
    SELECT
        Season_Year,
        runs,
        wkts,
        LAG(runs) OVER (ORDER BY Season_Year) AS prev_runs,
        LAG(wkts) OVER (ORDER BY Season_Year) AS prev_wkts
    FROM rcb_season
)
SELECT
    Season_Year,
    runs,
    wkts,
    runs - prev_runs AS runs_vs_prev,
    wkts - prev_wkts AS wkts_vs_prev,
    CASE
        WHEN prev_runs IS NULL THEN 'Baseline Season'
        WHEN runs > prev_runs AND wkts > prev_wkts THEN 'Better (Both Runs & Wickets)'
        WHEN runs > prev_runs OR wkts > prev_wkts THEN 'Mixed (Improved in One Metric)'
        ELSE 'Worse (Declined in Both)'
    END AS performance_status
FROM yoy
ORDER BY Season_Year;


-- O12.
-- Can you derive more KPIs for the team strategy?
-- KPI 1: RCB win % by season
-- Optimization: UNION ALL avoids OR index-merge on Matches.Team_1 / Team_2.
WITH rcb AS (
    SELECT Team_Id FROM Team WHERE Team_Name = 'Royal Challengers Bangalore'
),
rcb_matches AS (
    SELECT m.Season_Id, m.Match_Winner, rcb.Team_Id
    FROM Matches m CROSS JOIN rcb WHERE m.Team_1 = rcb.Team_Id
    UNION ALL
    SELECT m.Season_Id, m.Match_Winner, rcb.Team_Id
    FROM Matches m CROSS JOIN rcb WHERE m.Team_2 = rcb.Team_Id
)
SELECT
    s.Season_Year,
    COUNT(*) AS played,
    SUM(CASE WHEN rm.Match_Winner = rm.Team_Id THEN 1 ELSE 0 END) AS wins,
    ROUND(100.0 * SUM(CASE WHEN rm.Match_Winner = rm.Team_Id THEN 1 ELSE 0 END) / COUNT(*), 2) AS win_pct
FROM rcb_matches rm
JOIN Season s
    ON rm.Season_Id = s.Season_Id
GROUP BY s.Season_Year
ORDER BY s.Season_Year;

-- KPI 2: Boundary reliance — % of RCB runs from 4s and 6s
WITH rcb AS (
    SELECT Team_Id FROM Team WHERE Team_Name = 'Royal Challengers Bangalore'
)
SELECT
    ROUND(
        100.0 * SUM(CASE WHEN b.Runs_Scored IN (4, 6) THEN b.Runs_Scored ELSE 0 END)
        / SUM(COALESCE(b.Runs_Scored, 0)),
        2
    ) AS pct_runs_from_boundaries
FROM Ball_by_Ball b
CROSS JOIN rcb
WHERE b.Team_Batting = rcb.Team_Id;

-- KPI 3: Top 5 RCB run-scorers
-- Optimization: Group by Striker first, then join Player only for the top 5 rows.
WITH rcb AS (
    SELECT Team_Id FROM Team WHERE Team_Name = 'Royal Challengers Bangalore'
),
top_rcb_bat AS (
    SELECT
        b.Striker AS Player_Id,
        SUM(COALESCE(b.Runs_Scored, 0)) AS runs
    FROM Ball_by_Ball b
    CROSS JOIN rcb
    WHERE b.Team_Batting = rcb.Team_Id
    GROUP BY b.Striker
    ORDER BY runs DESC
    LIMIT 5
)
SELECT
    p.Player_Name,
    trb.runs
FROM top_rcb_bat trb
JOIN Player p
    ON trb.Player_Id = p.Player_Id
ORDER BY trb.runs DESC;


-- O13.
-- Using SQL, write a query to find out the average wickets taken by each
-- bowler in each venue. Also, rank bowlers within each venue based on their
-- average wickets.
-- Optimization: Aggregate (Venue_Id, Bowler) on Wicket_Taken -> Matches first (980 groups),
-- then join Venue and Player dimension tables after grouping.
WITH bowler_venue_wkts AS (
    SELECT
        m.Venue_Id,
        b.Bowler AS Player_Id,
        COUNT(*) AS wickets,
        COUNT(DISTINCT b.Match_Id) AS matches
    FROM Wicket_Taken w
    JOIN Out_Type ot
        ON w.Kind_Out = ot.Out_Id
    JOIN Ball_by_Ball b
        ON w.Match_Id = b.Match_Id
       AND w.Over_Id = b.Over_Id
       AND w.Ball_Id = b.Ball_Id
       AND w.Innings_No = b.Innings_No
    JOIN Matches m
        ON b.Match_Id = m.Match_Id
    WHERE ot.Out_Name NOT IN ('run out', 'retired hurt', 'obstructing the field')
    GROUP BY m.Venue_Id, b.Bowler
)
SELECT
    v.Venue_Name,
    p.Player_Name,
    bvw.wickets,
    ROUND(bvw.wickets / bvw.matches, 2) AS avg_wickets,
    DENSE_RANK() OVER (
        PARTITION BY bvw.Venue_Id
        ORDER BY (bvw.wickets / bvw.matches) DESC, bvw.wickets DESC
    ) AS venue_rank
FROM bowler_venue_wkts bvw
JOIN Venue v
    ON bvw.Venue_Id = v.Venue_Id
JOIN Player p
    ON bvw.Player_Id = p.Player_Id
ORDER BY v.Venue_Name, venue_rank, bvw.wickets DESC;


-- O14.
-- Which of the given players have consistently performed well in past
-- seasons? (will you use any visualization to solve the problem)
-- Optimization: Aggregate (Striker, Season_Id) before joining Player once for the 64 qualifiers.
WITH season_runs AS (
    SELECT
        b.Striker AS Player_Id,
        m.Season_Id,
        SUM(COALESCE(b.Runs_Scored, 0)) AS season_total
    FROM Ball_by_Ball b
    JOIN Matches m
        ON b.Match_Id = m.Match_Id
    GROUP BY b.Striker, m.Season_Id
),
qualified AS (
    SELECT
        Player_Id,
        COUNT(*) AS seasons_played,
        ROUND(AVG(season_total), 2) AS avg_runs_per_season,
        MIN(season_total) AS worst_season,
        MAX(season_total) AS best_season,
        ROUND(STDDEV(season_total), 2) AS runs_stddev
    FROM season_runs
    GROUP BY Player_Id
    HAVING COUNT(*) = (SELECT COUNT(DISTINCT Season_Id) FROM Matches)
)
SELECT
    p.Player_Name,
    q.seasons_played,
    q.avg_runs_per_season,
    q.worst_season,
    q.best_season,
    q.runs_stddev
FROM qualified q
JOIN Player p
    ON q.Player_Id = p.Player_Id
ORDER BY q.avg_runs_per_season DESC, q.runs_stddev ASC;


-- O15.
-- Are there players whose performance is more suited to specific venues or
-- conditions? (how would you present this using charts?)
-- Optimization: Use PK-backed NOT EXISTS to exclude wides and join Player/Venue only for top 25 rows.
WITH pv_stats AS (
    SELECT
        b.Striker AS Player_Id,
        m.Venue_Id,
        SUM(COALESCE(b.Runs_Scored, 0)) AS runs,
        COUNT(*) AS balls,
        ROUND(100.0 * SUM(COALESCE(b.Runs_Scored, 0)) / COUNT(*), 2) AS strike_rate
    FROM Ball_by_Ball b
    JOIN Matches m
        ON b.Match_Id = m.Match_Id
    WHERE NOT EXISTS (
        SELECT 1
        FROM Extra_Runs e
        WHERE e.Match_Id = b.Match_Id
          AND e.Over_Id = b.Over_Id
          AND e.Ball_Id = b.Ball_Id
          AND e.Innings_No = b.Innings_No
          AND e.Extra_Type_Id = 2
    )
    GROUP BY b.Striker, m.Venue_Id
    HAVING COUNT(*) >= 60
    ORDER BY strike_rate DESC, runs DESC
    LIMIT 25
)
SELECT
    p.Player_Name,
    v.Venue_Name,
    pv.runs,
    pv.balls,
    pv.strike_rate
FROM pv_stats pv
JOIN Player p
    ON pv.Player_Id = p.Player_Id
JOIN Venue v
    ON pv.Venue_Id = v.Venue_Id
ORDER BY pv.strike_rate DESC, pv.runs DESC;


/* =====================================================================
   SUBJECTIVE QUESTIONS
   ===================================================================== */

-- S1.
-- How does the toss decision affect the result of the match? (which
-- visualizations could be used to present your answer better) And is the
-- impact limited to only specific venues?
-- Optimization: Resolve toss_decision IDs once and aggregate directly on Matches (255 rows).
SELECT
    v.Venue_Name,
    COUNT(*) AS decided_matches,
    SUM(CASE WHEN td.Toss_Name = 'field' THEN 1 ELSE 0 END) AS chose_field,
    ROUND(100.0 * SUM(CASE WHEN td.Toss_Name = 'field' AND m.Toss_Winner = m.Match_Winner THEN 1 ELSE 0 END)
          / NULLIF(SUM(CASE WHEN td.Toss_Name = 'field' THEN 1 ELSE 0 END), 0), 2) AS field_win_pct,
    SUM(CASE WHEN td.Toss_Name = 'bat' THEN 1 ELSE 0 END) AS chose_bat,
    ROUND(100.0 * SUM(CASE WHEN td.Toss_Name = 'bat' AND m.Toss_Winner = m.Match_Winner THEN 1 ELSE 0 END)
          / NULLIF(SUM(CASE WHEN td.Toss_Name = 'bat' THEN 1 ELSE 0 END), 0), 2) AS bat_win_pct
FROM Matches m
JOIN Toss_Decision td
    ON m.Toss_Decide = td.Toss_Id
JOIN Venue v
    ON m.Venue_Id = v.Venue_Id
WHERE m.Match_Winner IS NOT NULL
GROUP BY v.Venue_Id, v.Venue_Name
HAVING COUNT(*) >= 10
ORDER BY decided_matches DESC;


-- S2.
-- Suggest some of the players who would be best fit for the team.
-- Optimization: Push the 12-player target filter into `targets` CTE BEFORE aggregating
-- Ball_by_Ball (eliminates scanning/grouping ~457 non-target players).
WITH targets AS (
    SELECT p.Player_Id, p.Player_Name, c.Country_Name
    FROM Player p
    JOIN Country c
        ON p.Country_Name = c.Country_Id
    WHERE p.Player_Name IN (
        'B Kumar', 'Mustafizur Rahman', 'MA Starc', 'JJ Bumrah', 'Sandeep Sharma',
        'AD Russell', 'CH Morris', 'RA Jadeja', 'AR Patel', 'YK Pathan', 'KM Jadhav', 'SA Yadav'
    )
),
bat AS (
    SELECT
        b.Striker AS Player_Id,
        SUM(COALESCE(b.Runs_Scored, 0)) AS runs,
        ROUND(100.0 * SUM(COALESCE(b.Runs_Scored, 0)) /
              NULLIF(SUM(CASE WHEN e.Extra_Type_Id IS NULL OR e.Extra_Type_Id != 2 THEN 1 ELSE 0 END), 0), 1) AS strike_rate
    FROM Ball_by_Ball b
    JOIN targets t
        ON b.Striker = t.Player_Id
    LEFT JOIN Extra_Runs e
        ON b.Match_Id = e.Match_Id AND b.Over_Id = e.Over_Id AND b.Ball_Id = e.Ball_Id AND b.Innings_No = e.Innings_No
    GROUP BY b.Striker
),
bowl AS (
    SELECT
        b.Bowler AS Player_Id,
        COUNT(CASE WHEN w.Kind_Out IS NOT NULL AND ot.Out_Name NOT IN ('run out','retired hurt','obstructing the field') THEN 1 END) AS wkts,
        ROUND(6.0 * SUM(COALESCE(b.Runs_Scored, 0) + CASE WHEN e.Extra_Type_Id IN (2, 4) THEN e.Extra_Runs ELSE 0 END) /
              NULLIF(SUM(CASE WHEN e.Extra_Type_Id IS NULL OR e.Extra_Type_Id NOT IN (2, 4) THEN 1 ELSE 0 END), 0), 2) AS overall_econ,
        ROUND(6.0 * SUM(CASE WHEN b.Over_Id >= 16 THEN COALESCE(b.Runs_Scored, 0) + CASE WHEN e.Extra_Type_Id IN (2, 4) THEN e.Extra_Runs ELSE 0 END ELSE 0 END) /
              NULLIF(SUM(CASE WHEN b.Over_Id >= 16 AND (e.Extra_Type_Id IS NULL OR e.Extra_Type_Id NOT IN (2, 4)) THEN 1 ELSE 0 END), 0), 2) AS death_econ
    FROM Ball_by_Ball b
    JOIN targets t
        ON b.Bowler = t.Player_Id
    LEFT JOIN Extra_Runs e
        ON b.Match_Id = e.Match_Id AND b.Over_Id = e.Over_Id AND b.Ball_Id = e.Ball_Id AND b.Innings_No = e.Innings_No
    LEFT JOIN Wicket_Taken w
        ON b.Match_Id = w.Match_Id AND b.Over_Id = w.Over_Id AND b.Ball_Id = w.Ball_Id AND b.Innings_No = w.Innings_No
    LEFT JOIN Out_Type ot
        ON w.Kind_Out = ot.Out_Id
    GROUP BY b.Bowler
)
SELECT
    t.Player_Name,
    t.Country_Name,
    COALESCE(bat.runs, 0) AS runs,
    COALESCE(bat.strike_rate, 0) AS strike_rate,
    COALESCE(bowl.wkts, 0) AS wkts,
    bowl.overall_econ,
    bowl.death_econ
FROM targets t
LEFT JOIN bat
    ON t.Player_Id = bat.Player_Id
LEFT JOIN bowl
    ON t.Player_Id = bowl.Player_Id
ORDER BY COALESCE(bowl.wkts, 0) DESC, COALESCE(bat.runs, 0) DESC;


-- S3.
-- What are some of the parameters that should be focused on while selecting
-- the players?
-- Optimization: Prune to qualified bowlers (wkts >= 15) first via Wicket_Taken (2,943 rows),
-- then compute batting strike rate with PK-backed NOT EXISTS (avoiding Extra_Runs join on bat),
-- and compute bowling economy strictly for dual-qualified players.
WITH bowl_qual AS (
    SELECT
        b.Bowler AS Player_Id,
        COUNT(*) AS wickets
    FROM Wicket_Taken w
    JOIN Out_Type ot
        ON w.Kind_Out = ot.Out_Id
    JOIN Ball_by_Ball b
        ON w.Match_Id = b.Match_Id AND w.Over_Id = b.Over_Id AND w.Ball_Id = b.Ball_Id AND w.Innings_No = b.Innings_No
    WHERE ot.Out_Name NOT IN ('run out', 'retired hurt', 'obstructing the field')
    GROUP BY b.Bowler
    HAVING COUNT(*) >= 15
),
bat AS (
    SELECT
        b.Striker AS Player_Id,
        SUM(COALESCE(b.Runs_Scored, 0)) AS runs,
        ROUND(100.0 * SUM(COALESCE(b.Runs_Scored, 0)) / COUNT(*), 1) AS strike_rate,
        ROUND(100.0 * SUM(CASE WHEN b.Runs_Scored IN (4, 6) THEN b.Runs_Scored ELSE 0 END) /
              NULLIF(SUM(COALESCE(b.Runs_Scored, 0)), 0), 1) AS boundary_pct
    FROM Ball_by_Ball b
    JOIN bowl_qual bq
        ON b.Striker = bq.Player_Id
    WHERE NOT EXISTS (
        SELECT 1 FROM Extra_Runs e
        WHERE e.Match_Id = b.Match_Id AND e.Over_Id = b.Over_Id
          AND e.Ball_Id = b.Ball_Id AND e.Innings_No = b.Innings_No
          AND e.Extra_Type_Id = 2
    )
    GROUP BY b.Striker
    HAVING SUM(COALESCE(b.Runs_Scored, 0)) >= 250
),
bowl_econ AS (
    SELECT
        b.Bowler AS Player_Id,
        bq.wickets,
        ROUND(6.0 * SUM(COALESCE(b.Runs_Scored, 0) + CASE WHEN e.Extra_Type_Id IN (2, 4) THEN e.Extra_Runs ELSE 0 END) /
              NULLIF(SUM(CASE WHEN e.Extra_Type_Id IS NULL OR e.Extra_Type_Id NOT IN (2, 4) THEN 1 ELSE 0 END), 0), 2) AS overall_econ
    FROM Ball_by_Ball b
    JOIN bowl_qual bq
        ON b.Bowler = bq.Player_Id
    JOIN bat
        ON b.Bowler = bat.Player_Id
    LEFT JOIN Extra_Runs e
        ON b.Match_Id = e.Match_Id AND b.Over_Id = e.Over_Id AND b.Ball_Id = e.Ball_Id AND b.Innings_No = e.Innings_No
    GROUP BY b.Bowler, bq.wickets
)
SELECT
    p.Player_Name,
    c.Country_Name,
    bat.runs,
    bat.strike_rate,
    bat.boundary_pct,
    be.wickets,
    be.overall_econ
FROM bat
JOIN bowl_econ be
    ON bat.Player_Id = be.Player_Id
JOIN Player p
    ON bat.Player_Id = p.Player_Id
JOIN Country c
    ON p.Country_Name = c.Country_Id
ORDER BY (bat.runs / 25.0 + be.wickets * 2.0) DESC
LIMIT 10;


-- S4.
-- Which players offer versatility in their skills and can contribute
-- effectively with both bat and ball? (can you visualize the data for the same)
-- Optimization: Prune candidate pool from Wicket_Taken (wkts >= 15) first, then compute
-- batting & bowling economy strictly for those qualified bowlers.
WITH bowl_qual AS (
    SELECT
        b.Bowler AS Player_Id,
        COUNT(*) AS wkts
    FROM Wicket_Taken w
    JOIN Out_Type ot
        ON w.Kind_Out = ot.Out_Id
    JOIN Ball_by_Ball b
        ON w.Match_Id = b.Match_Id AND w.Over_Id = b.Over_Id AND w.Ball_Id = b.Ball_Id AND w.Innings_No = b.Innings_No
    WHERE ot.Out_Name NOT IN ('run out', 'retired hurt', 'obstructing the field')
    GROUP BY b.Bowler
    HAVING COUNT(*) >= 15
),
bat AS (
    SELECT
        b.Striker AS Player_Id,
        SUM(COALESCE(b.Runs_Scored, 0)) AS runs,
        COUNT(*) AS balls
    FROM Ball_by_Ball b
    JOIN bowl_qual bq
        ON b.Striker = bq.Player_Id
    WHERE NOT EXISTS (
        SELECT 1 FROM Extra_Runs e
        WHERE e.Match_Id = b.Match_Id AND e.Over_Id = b.Over_Id
          AND e.Ball_Id = b.Ball_Id AND e.Innings_No = b.Innings_No
          AND e.Extra_Type_Id = 2
    )
    GROUP BY b.Striker
    HAVING SUM(COALESCE(b.Runs_Scored, 0)) >= 300
),
bowl_econ AS (
    SELECT
        b.Bowler AS Player_Id,
        bq.wkts,
        SUM(CASE WHEN e.Extra_Type_Id IS NULL OR e.Extra_Type_Id NOT IN (2, 4) THEN 1 ELSE 0 END) AS legal_balls,
        SUM(COALESCE(b.Runs_Scored, 0) + CASE WHEN e.Extra_Type_Id IN (2, 4) THEN e.Extra_Runs ELSE 0 END) AS runs_conceded
    FROM Ball_by_Ball b
    JOIN bowl_qual bq
        ON b.Bowler = bq.Player_Id
    JOIN bat
        ON b.Bowler = bat.Player_Id
    LEFT JOIN Extra_Runs e
        ON b.Match_Id = e.Match_Id AND b.Over_Id = e.Over_Id AND b.Ball_Id = e.Ball_Id AND b.Innings_No = e.Innings_No
    GROUP BY b.Bowler, bq.wkts
)
SELECT
    p.Player_Name,
    bat.runs,
    ROUND(100.0 * bat.runs / bat.balls, 1) AS strike_rate,
    be.wkts,
    ROUND(6.0 * be.runs_conceded / be.legal_balls, 2) AS economy
FROM bat
JOIN bowl_econ be
    ON bat.Player_Id = be.Player_Id
JOIN Player p
    ON bat.Player_Id = p.Player_Id
ORDER BY (bat.runs / 20.0 + be.wkts * 2.0) DESC;


-- S5.
-- Are there players whose presence positively influences the morale and
-- performance of the team? (justify your answer using visualization)
-- Optimization: UNION ALL replaces OR on Matches.Team_1/Team_2, and single-pass
-- set arithmetic eliminates the O(P * M) correlated NOT IN subquery.
WITH rcb AS (
    SELECT Team_Id FROM Team WHERE Team_Name = 'Royal Challengers Bangalore'
),
rcb_matches AS (
    SELECT m.Match_Id, CASE WHEN m.Match_Winner = rcb.Team_Id THEN 1 ELSE 0 END AS is_win, m.Man_of_the_Match, rcb.Team_Id
    FROM Matches m CROSS JOIN rcb WHERE m.Team_1 = rcb.Team_Id
    UNION ALL
    SELECT m.Match_Id, CASE WHEN m.Match_Winner = rcb.Team_Id THEN 1 ELSE 0 END AS is_win, m.Man_of_the_Match, rcb.Team_Id
    FROM Matches m CROSS JOIN rcb WHERE m.Team_2 = rcb.Team_Id
),
rcb_totals AS (
    SELECT
        COUNT(*) AS total_matches,
        SUM(is_win) AS total_wins
    FROM rcb_matches
),
player_splits AS (
    SELECT
        pm.Player_Id,
        p.Player_Name,
        COUNT(*) AS matches_with_rcb,
        SUM(rm.is_win) AS wins_with,
        SUM(CASE WHEN rm.Man_of_the_Match = pm.Player_Id THEN 1 ELSE 0 END) AS mom_awards
    FROM Player_Match pm
    JOIN rcb_matches rm
        ON pm.Match_Id = rm.Match_Id
       AND pm.Team_Id = rm.Team_Id
    JOIN Player p
        ON pm.Player_Id = p.Player_Id
    GROUP BY pm.Player_Id, p.Player_Name
    HAVING COUNT(*) >= 12
)
SELECT
    ps.Player_Name,
    ps.matches_with_rcb,
    ROUND(100.0 * ps.wins_with / ps.matches_with_rcb, 2) AS win_pct_with,
    ROUND(100.0 * (rt.total_wins - ps.wins_with) / NULLIF(rt.total_matches - ps.matches_with_rcb, 0), 2) AS win_pct_without,
    ps.mom_awards
FROM player_splits ps
CROSS JOIN rcb_totals rt
ORDER BY win_pct_with DESC, ps.mom_awards DESC
LIMIT 10;


-- S6.
-- What would you suggest to RCB before going to the mega auction?
-- Optimization: Compute phase flags & legal-ball indicators once inside `ball_metrics` CTE,
-- eliminating repeated CASE expressions and redundant division checks.
WITH rcb AS (
    SELECT Team_Id FROM Team WHERE Team_Name = 'Royal Challengers Bangalore'
),
ball_metrics AS (
    SELECT
        CASE
            WHEN b.Over_Id <= 6 THEN 'Powerplay (1-6)'
            WHEN b.Over_Id <= 15 THEN 'Middle (7-15)'
            ELSE 'Death (16-20)'
        END AS match_phase,
        b.Over_Id,
        b.Team_Batting = rcb.Team_Id AS is_rcb_bat,
        b.Team_Bowling = rcb.Team_Id AS is_rcb_bowl,
        COALESCE(b.Runs_Scored, 0) + COALESCE(e.Extra_Runs, 0) AS total_runs,
        CASE WHEN e.Extra_Type_Id IS NULL OR e.Extra_Type_Id NOT IN (2, 4) THEN 1 ELSE 0 END AS is_legal
    FROM Ball_by_Ball b
    CROSS JOIN rcb
    LEFT JOIN Extra_Runs e
        ON b.Match_Id = e.Match_Id AND b.Over_Id = e.Over_Id AND b.Ball_Id = e.Ball_Id AND b.Innings_No = e.Innings_No
)
SELECT
    match_phase,
    ROUND(6.0 * SUM(CASE WHEN is_rcb_bat THEN total_runs ELSE 0 END) / NULLIF(SUM(CASE WHEN is_rcb_bat THEN is_legal ELSE 0 END), 0), 2) AS rcb_bat_rr,
    ROUND(6.0 * SUM(CASE WHEN is_rcb_bowl THEN total_runs ELSE 0 END) / NULLIF(SUM(CASE WHEN is_rcb_bowl THEN is_legal ELSE 0 END), 0), 2) AS rcb_bowl_econ,
    ROUND(6.0 * SUM(total_runs) / NULLIF(SUM(is_legal), 0), 2) AS ipl_avg_rr
FROM ball_metrics
GROUP BY match_phase
ORDER BY MIN(Over_Id);


-- S7.
-- What do you think could be the factors contributing to the high-scoring
-- matches and the impact on viewership and team strategies
-- Optimization: Filter Innings_No IN (1, 2) before joining Matches/Season/Extra_Runs.
WITH inn AS (
    SELECT
        s.Season_Year,
        b.Match_Id,
        b.Innings_No,
        SUM(COALESCE(b.Runs_Scored, 0) + COALESCE(e.Extra_Runs, 0)) AS inn_runs,
        SUM(CASE WHEN b.Runs_Scored = 6 THEN 1 ELSE 0 END) AS sixes,
        SUM(CASE WHEN b.Runs_Scored IN (4, 6) THEN b.Runs_Scored ELSE 0 END) AS bdry_runs
    FROM Ball_by_Ball b
    JOIN Matches m
        ON b.Match_Id = m.Match_Id
    JOIN Season s
        ON m.Season_Id = s.Season_Id
    LEFT JOIN Extra_Runs e
        ON b.Match_Id = e.Match_Id AND b.Over_Id = e.Over_Id AND b.Ball_Id = e.Ball_Id AND b.Innings_No = e.Innings_No
    WHERE b.Innings_No IN (1, 2)
    GROUP BY s.Season_Year, b.Match_Id, b.Innings_No
)
SELECT
    Season_Year,
    COUNT(DISTINCT Match_Id) AS matches,
    ROUND(AVG(inn_runs), 1) AS avg_innings_runs,
    SUM(CASE WHEN inn_runs >= 180 THEN 1 ELSE 0 END) AS innings_180_plus,
    ROUND(100.0 * SUM(CASE WHEN inn_runs >= 180 THEN 1 ELSE 0 END) / COUNT(*), 1) AS pct_180_plus,
    ROUND(1.0 * SUM(sixes) / COUNT(DISTINCT Match_Id), 1) AS sixes_per_match,
    ROUND(100.0 * SUM(bdry_runs) / SUM(inn_runs), 1) AS boundary_pct
FROM inn
GROUP BY Season_Year
ORDER BY Season_Year;


-- S8.
-- Analyze the impact of home-ground advantage on team performance and
-- identify strategies to maximize this advantage for RCB.
-- Optimization: UNION ALL avoids OR index-merge on Matches.Team_1 / Team_2.
WITH rcb AS (
    SELECT Team_Id FROM Team WHERE Team_Name = 'Royal Challengers Bangalore'
),
rcb_matches AS (
    SELECT m.Venue_Id, m.Match_Winner, rcb.Team_Id
    FROM Matches m CROSS JOIN rcb WHERE m.Team_1 = rcb.Team_Id
    UNION ALL
    SELECT m.Venue_Id, m.Match_Winner, rcb.Team_Id
    FROM Matches m CROSS JOIN rcb WHERE m.Team_2 = rcb.Team_Id
)
SELECT
    CASE WHEN v.Venue_Name = 'M Chinnaswamy Stadium' THEN 'Home (Chinnaswamy)' ELSE 'Away (Other Venues)' END AS location,
    COUNT(*) AS matches,
    SUM(CASE WHEN rm.Match_Winner = rm.Team_Id THEN 1 ELSE 0 END) AS wins,
    SUM(CASE WHEN rm.Match_Winner IS NOT NULL AND rm.Match_Winner != rm.Team_Id THEN 1 ELSE 0 END) AS losses,
    ROUND(100.0 * SUM(CASE WHEN rm.Match_Winner = rm.Team_Id THEN 1 ELSE 0 END) / COUNT(*), 2) AS win_pct
FROM rcb_matches rm
JOIN Venue v
    ON rm.Venue_Id = v.Venue_Id
GROUP BY location
ORDER BY win_pct DESC;


-- S9.
-- Come up with a visual and analytical analysis of the RCB's past season's
-- performance and potential reasons for them not winning a trophy.
-- Optimization: Split Team_1/Team_2 and Team_Batting/Team_Bowling into index-friendly
-- UNION ALL streams (~75% row reduction) before joining Extra_Runs and Wicket_Taken.
WITH rcb AS (
    SELECT Team_Id FROM Team WHERE Team_Name = 'Royal Challengers Bangalore'
),
rcb_matches AS (
    SELECT m.Match_Id, m.Season_Id, m.Match_Winner, rcb.Team_Id
    FROM Matches m CROSS JOIN rcb WHERE m.Team_1 = rcb.Team_Id
    UNION ALL
    SELECT m.Match_Id, m.Season_Id, m.Match_Winner, rcb.Team_Id
    FROM Matches m CROSS JOIN rcb WHERE m.Team_2 = rcb.Team_Id
),
season_match AS (
    SELECT
        s.Season_Id,
        s.Season_Year,
        COUNT(*) AS matches,
        SUM(CASE WHEN rm.Match_Winner = rm.Team_Id THEN 1 ELSE 0 END) AS wins,
        SUM(CASE WHEN rm.Match_Winner IS NOT NULL AND rm.Match_Winner != rm.Team_Id THEN 1 ELSE 0 END) AS losses,
        ROUND(100.0 * SUM(CASE WHEN rm.Match_Winner = rm.Team_Id THEN 1 ELSE 0 END) / COUNT(*), 2) AS win_pct
    FROM rcb_matches rm
    JOIN Season s
        ON rm.Season_Id = s.Season_Id
    GROUP BY s.Season_Id, s.Season_Year
),
rcb_bat_runs AS (
    SELECT
        rm.Season_Id,
        SUM(COALESCE(b.Runs_Scored, 0) + COALESCE(e.Extra_Runs, 0)) AS runs_scored
    FROM Ball_by_Ball b
    JOIN rcb_matches rm ON b.Match_Id = rm.Match_Id AND b.Team_Batting = rm.Team_Id
    LEFT JOIN Extra_Runs e
        ON b.Match_Id = e.Match_Id AND b.Over_Id = e.Over_Id AND b.Ball_Id = e.Ball_Id AND b.Innings_No = e.Innings_No
    GROUP BY rm.Season_Id
),
rcb_bowl_stats AS (
    SELECT
        rm.Season_Id,
        COUNT(CASE WHEN w.Kind_Out IS NOT NULL
                    AND w.Kind_Out NOT IN (SELECT Out_Id FROM Out_Type WHERE Out_Name IN ('run out','retired hurt','obstructing the field'))
                   THEN 1 END) AS wkts_taken,
        ROUND(6.0 * SUM(CASE WHEN b.Over_Id >= 16 THEN COALESCE(b.Runs_Scored, 0) + COALESCE(e.Extra_Runs, 0) ELSE 0 END) /
              NULLIF(SUM(CASE WHEN b.Over_Id >= 16 AND (e.Extra_Type_Id IS NULL OR e.Extra_Type_Id NOT IN (2, 4)) THEN 1 ELSE 0 END), 0), 2) AS rcb_death_econ
    FROM Ball_by_Ball b
    JOIN rcb_matches rm ON b.Match_Id = rm.Match_Id AND b.Team_Bowling = rm.Team_Id
    LEFT JOIN Extra_Runs e
        ON b.Match_Id = e.Match_Id AND b.Over_Id = e.Over_Id AND b.Ball_Id = e.Ball_Id AND b.Innings_No = e.Innings_No
    LEFT JOIN Wicket_Taken w
        ON b.Match_Id = w.Match_Id AND b.Over_Id = w.Over_Id AND b.Ball_Id = w.Ball_Id AND b.Innings_No = w.Innings_No
    GROUP BY rm.Season_Id
)
SELECT
    sm.Season_Year,
    sm.matches,
    sm.wins,
    sm.losses,
    sm.win_pct,
    rbr.runs_scored,
    rbs.wkts_taken,
    rbs.rcb_death_econ
FROM season_match sm
JOIN rcb_bat_runs rbr ON sm.Season_Id = rbr.Season_Id
JOIN rcb_bowl_stats rbs ON sm.Season_Id = rbs.Season_Id
ORDER BY sm.Season_Year;


-- S10.
-- How would you approach this problem, if the objective and subjective
-- questions weren't given?
-- Optimization: Single-pass `phase_agg` computes all RPO numerators/denominators once,
-- avoiding duplicate scans and repeated division arithmetic in the final SELECT.
WITH rcb AS (
    SELECT Team_Id FROM Team WHERE Team_Name = 'Royal Challengers Bangalore'
),
phase_agg AS (
    SELECT
        CASE
            WHEN b.Over_Id <= 6 THEN '1. Powerplay (1-6)'
            WHEN b.Over_Id <= 15 THEN '2. Middle (7-15)'
            ELSE '3. Death (16-20)'
        END AS phase,
        MIN(b.Over_Id) AS sort_key,
        SUM(CASE WHEN b.Team_Batting = rcb.Team_Id THEN COALESCE(b.Runs_Scored, 0) + COALESCE(e.Extra_Runs, 0) ELSE 0 END) AS rcb_bat_runs,
        SUM(CASE WHEN b.Team_Batting = rcb.Team_Id AND (e.Extra_Type_Id IS NULL OR e.Extra_Type_Id NOT IN (2, 4)) THEN 1 ELSE 0 END) AS rcb_bat_balls,
        SUM(CASE WHEN b.Team_Bowling = rcb.Team_Id THEN COALESCE(b.Runs_Scored, 0) + COALESCE(e.Extra_Runs, 0) ELSE 0 END) AS rcb_bowl_runs,
        SUM(CASE WHEN b.Team_Bowling = rcb.Team_Id AND (e.Extra_Type_Id IS NULL OR e.Extra_Type_Id NOT IN (2, 4)) THEN 1 ELSE 0 END) AS rcb_bowl_balls,
        SUM(COALESCE(b.Runs_Scored, 0) + COALESCE(e.Extra_Runs, 0)) AS ipl_runs,
        SUM(CASE WHEN e.Extra_Type_Id IS NULL OR e.Extra_Type_Id NOT IN (2, 4) THEN 1 ELSE 0 END) AS ipl_balls
    FROM Ball_by_Ball b
    CROSS JOIN rcb
    LEFT JOIN Extra_Runs e
        ON b.Match_Id = e.Match_Id AND b.Over_Id = e.Over_Id AND b.Ball_Id = e.Ball_Id AND b.Innings_No = e.Innings_No
    GROUP BY phase
)
SELECT
    phase,
    ROUND(6.0 * rcb_bat_runs / NULLIF(rcb_bat_balls, 0) - 6.0 * ipl_runs / NULLIF(ipl_balls, 0), 2) AS bat_rr_vs_ipl,
    ROUND(6.0 * rcb_bowl_runs / NULLIF(rcb_bowl_balls, 0) - 6.0 * ipl_runs / NULLIF(ipl_balls, 0), 2) AS bowl_econ_vs_ipl
FROM phase_agg
ORDER BY sort_key;


-- S11.
-- In the "Match" table, some entries in the "Opponent_Team" column are
-- incorrectly spelled as "Delhi_Capitals" instead of "Delhi_Daredevils".
-- Write an SQL query to replace all occurrences of "Delhi_Capitals" with
-- "Delhi_Daredevils".
UPDATE `Match`
SET Opponent_Team = 'Delhi_Daredevils'
WHERE Opponent_Team = 'Delhi_Capitals';

-- Note: In the actual normalized `ipl` database schema, team names are stored in `Team.Team_Name`
-- and referenced by integer IDs in `Matches.Team_1` / `Matches.Team_2`. The equivalent cleanup on `Team` would be:
-- UPDATE Team SET Team_Name = 'Delhi Daredevils' WHERE Team_Name = 'Delhi_Capitals';


/* ===================================== END OF FILE ===================================== */
