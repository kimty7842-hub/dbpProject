-- =====================================================================
-- reference_schema.sql 로 만든 객체를 모두 지운다. (다시 만들기 전에 실행)
-- 없는 객체는 건너뛴다.
-- =====================================================================
BEGIN
    FOR o IN (SELECT 'TRIGGER TRG_GRANT_USAGE' AS stmt FROM dual UNION ALL
              SELECT 'TRIGGER TRG_GRANT_CHECK' FROM dual UNION ALL
              SELECT 'PROCEDURE SP_FIND_ELIGIBLE_BENEFITS' FROM dual UNION ALL
              SELECT 'PROCEDURE SP_DELETE_MEMBER' FROM dual UNION ALL
              SELECT 'PACKAGE PKG_GRANT' FROM dual UNION ALL
              SELECT 'TABLE BENEFIT_USAGE CASCADE CONSTRAINTS' FROM dual UNION ALL
              SELECT 'TABLE BENEFIT_GRANT CASCADE CONSTRAINTS' FROM dual UNION ALL
              SELECT 'TABLE BENEFIT CASCADE CONSTRAINTS' FROM dual UNION ALL
              SELECT 'TABLE DONATION CASCADE CONSTRAINTS' FROM dual UNION ALL
              SELECT 'TABLE MEMBER CASCADE CONSTRAINTS' FROM dual UNION ALL
              SELECT 'SEQUENCE SEQ_DONATION' FROM dual UNION ALL
              SELECT 'SEQUENCE SEQ_GRANT' FROM dual UNION ALL
              SELECT 'SEQUENCE SEQ_USAGE' FROM dual) LOOP
        BEGIN
            EXECUTE IMMEDIATE 'DROP ' || o.stmt;
        EXCEPTION
            WHEN OTHERS THEN NULL;   -- 없으면 건너뜀
        END;
    END LOOP;
END;
/
