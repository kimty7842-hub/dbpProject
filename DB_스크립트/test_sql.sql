-- 저장프로시저 : 회원별 지급 대상 혜택 선정
VAR rc REFCURSOR
EXEC SP_FIND_ELIGIBLE_BENEFITS('user01', :rc);
PRINT rc;
-----------------------------------------------------------------
-- 트리거 1 : 지급 정보 등록/변경/삭제 검증
-- 조건 미충족 → 트리거가 막음 (user09는 헌혈 1회)
INSERT INTO BENEFIT_GRANT (grant_no, member_id, benefit_no)
VALUES (SEQ_GRANT.NEXTVAL, 'user09', 2);

-- 조건 충족 → 통과 (user01은 29회, 혜택 2는 10회 필요)
INSERT INTO BENEFIT_GRANT (grant_no, member_id, benefit_no)
VALUES(SEQ_GRANT.NEXTVAL, 'user01', 2);

-- 결과 확인
SELECT *
FROM BENEFIT_GRANT
WHERE member_id = 'user01';

-- 트리거 2 : 사용 처리 시 사용 이력 자동 기록
-- 0) 실행 전 상태 확인
SELECT * FROM BENEFIT_GRANT WHERE member_id = 'user01' AND benefit_no = 2;

SELECT * FROM BENEFIT_USAGE;

-- 1) 현물이라 '지급 대기'로 들어갔다면 먼저 수령 처리
UPDATE BENEFIT_GRANT
SET grant_status = '지급 완료'
WHERE member_id = 'user01' AND benefit_no = 2 AND grant_status = '지급 대기';

-- 2) 사용 처리 → TRG_GRANT_USAGE 자동 실행
UPDATE BENEFIT_GRANT
SET grant_status = '사용 완료'
WHERE member_id = 'user01' AND benefit_no = 2;

-- 3) 실행 후 확인
SELECT * FROM BENEFIT_GRANT WHERE member_id = 'user01' AND benefit_no = 2;
SELECT * FROM BENEFIT_USAGE;

-- 트리거 3 : 헌혈 기록 삭제 시, 조건을 잃은 지급 대기 삭제
-- (0) 준비: user09가 혜택 1번에 응모 → '지급 대기'
INSERT INTO BENEFIT_GRANT (grant_no, member_id, benefit_no, grant_date, grant_status)
VALUES (SEQ_GRANT.NEXTVAL, 'user09', 1, SYSDATE, '지급 대기');

-- (1) 실행 전 확인
SELECT donation_no, member_id, donation_date, donation_type FROM DONATION WHERE member_id = 'user09';
SELECT grant_no, member_id, benefit_no, grant_status FROM BENEFIT_GRANT WHERE member_id = 'user09';

-- (2) 변경 명령 1개 → 트리거 자동 실행
DELETE FROM DONATION WHERE member_id = 'user09';

-- (3) 실행 후 확인
SELECT donation_no, member_id, donation_date, donation_type FROM DONATION WHERE member_id = 'user09';
SELECT grant_no, member_id, benefit_no, grant_status FROM BENEFIT_GRANT WHERE member_id = 'user09';