-- =====================================================================
-- 헌혈 이력 기반 혜택 통합 관리 시스템 : 스키마 (Oracle)
-- 자바 프로그램이 기대하는 테이블, 시퀀스, 프로시저, 트리거입니다.
--
-- 실행 방법: SQL Developer 에서 "스크립트 실행(F5)"
-- 다시 만들 때: drop_all.sql 을 먼저 실행
-- 이름을 다르게 만들었다면: src/main/java/bloodplus/repository/Sql.java 한 파일만 고치면 됩니다.
--
-- 문자 컬럼은 VARCHAR2(n CHAR) (글자 수 기준)로 만듭니다.
-- 바이트 기준이면 한글 한 글자가 3바이트라 이름, 혜택명이 조금만 길어도 ORA-12899 가 납니다.
-- =====================================================================

-- ---------- 테이블 (계획서 2.3 릴레이션 스키마) ----------
CREATE TABLE MEMBER (
                        member_id   VARCHAR2(20 CHAR)  PRIMARY KEY,          -- 아이디
                        password    VARCHAR2(100 CHAR) NOT NULL,             -- 비밀번호 (실서비스라면 STANDARD_HASH 로 저장)
                        name        VARCHAR2(30 CHAR)  NOT NULL,             -- 이름
                        phone       VARCHAR2(20 CHAR),                       -- 연락처
                        address     VARCHAR2(200 CHAR)                       -- 주소
);

CREATE TABLE DONATION (
                          donation_no     NUMBER        PRIMARY KEY,      -- 헌혈번호
                          member_id       VARCHAR2(20 CHAR)  NOT NULL REFERENCES MEMBER(member_id) ON DELETE CASCADE,
                          donation_date   DATE          NOT NULL,         -- 헌혈일자
                          donation_type   VARCHAR2(10 CHAR)  NOT NULL CHECK (donation_type IN ('전혈', '혈장', '혈소판')),
                          donation_region VARCHAR2(10 CHAR)  NOT NULL          -- 헌혈지역
);

CREATE TABLE BENEFIT (
                         benefit_no      NUMBER        PRIMARY KEY,      -- 혜택번호
                         benefit_name    VARCHAR2(100 CHAR) NOT NULL,         -- 혜택명
                         required_count  NUMBER        NOT NULL CHECK (required_count >= 1), -- 필요헌혈횟수
                         apply_start     DATE,                           -- 응모시작일 (NULL = 상시)
                         apply_end       DATE,                           -- 응모종료일
                         gift_type       VARCHAR2(30 CHAR)  NOT NULL,         -- 선물종류
                         target_type     VARCHAR2(10 CHAR),                   -- 조건 확장: 대상 헌혈종류 (NULL = 전체)
                         target_region   VARCHAR2(10 CHAR),                   -- 조건 확장: 대상 지역, 회원 주소와 비교 (NULL = 전국)
                         CONSTRAINT CK_BENEFIT_PERIOD CHECK (apply_start IS NULL OR apply_start <= apply_end)
);

CREATE TABLE BENEFIT_GRANT (
                               grant_no     NUMBER        PRIMARY KEY,         -- 지급번호
                               member_id    VARCHAR2(20 CHAR)  NOT NULL REFERENCES MEMBER(member_id) ON DELETE CASCADE,
                               benefit_no   NUMBER        NOT NULL REFERENCES BENEFIT(benefit_no),
                               grant_date   DATE          DEFAULT SYSDATE NOT NULL, -- 지급일자
                               grant_status VARCHAR2(20 CHAR)  DEFAULT '지급 대기' NOT NULL
                 CHECK (grant_status IN ('지급 대기', '지급 완료', '사용 완료')), -- 지급상태
                               CONSTRAINT UQ_GRANT_MEMBER_BENEFIT UNIQUE (member_id, benefit_no)        -- 중복 지급 방지
);

CREATE TABLE BENEFIT_USAGE (
                               usage_no    NUMBER        PRIMARY KEY,          -- 사용번호
                               member_id   VARCHAR2(20 CHAR)  NOT NULL REFERENCES MEMBER(member_id) ON DELETE CASCADE,
                               benefit_no  NUMBER        NOT NULL REFERENCES BENEFIT(benefit_no),
                               usage_date  DATE          DEFAULT SYSDATE NOT NULL -- 사용일자
);

CREATE SEQUENCE SEQ_DONATION;
CREATE SEQUENCE SEQ_GRANT;
CREATE SEQUENCE SEQ_USAGE;

-- ---------- 트리거 검사를 잠시 끄는 스위치 (회원 탈퇴 시 연쇄 삭제용) ----------
CREATE OR REPLACE PACKAGE PKG_GRANT AS
    g_bypass BOOLEAN := FALSE;
END PKG_GRANT;
/

-- ---------- ① 저장 프로시저 : 회원별 지급 대상 혜택 선정 ----------
CREATE OR REPLACE PROCEDURE SP_FIND_ELIGIBLE_BENEFITS (
    p_member_id IN  VARCHAR2,
    p_result    OUT SYS_REFCURSOR
) AS
    v_address MEMBER.address%TYPE;
BEGIN
SELECT address INTO v_address FROM MEMBER WHERE member_id = p_member_id;

OPEN p_result FOR
SELECT benefit_no, benefit_name, required_count, apply_start, apply_end,
       gift_type, target_type, target_region, my_count
FROM (
         SELECT b.*,
                (SELECT COUNT(*) FROM DONATION d
                 WHERE d.member_id = p_member_id
                   AND (b.target_type IS NULL OR d.donation_type = b.target_type)) AS my_count
         FROM BENEFIT b
         WHERE (b.apply_start IS NULL OR TRUNC(SYSDATE) BETWEEN b.apply_start AND b.apply_end)   -- 응모 기간
           AND (b.target_region IS NULL OR INSTR(v_address, b.target_region) > 0)                -- 주소(지역)
           AND NOT EXISTS (SELECT 1 FROM BENEFIT_GRANT g                                         -- 중복 지급 제외
                           WHERE g.member_id = p_member_id AND g.benefit_no = b.benefit_no)
     )
WHERE my_count >= required_count
ORDER BY benefit_no;
END;
/

-- ---------- 회원 탈퇴 ----------
CREATE OR REPLACE PROCEDURE SP_DELETE_MEMBER (p_member_id IN VARCHAR2) AS
BEGIN
    PKG_GRANT.g_bypass := TRUE;
DELETE FROM MEMBER WHERE member_id = p_member_id;   -- 헌혈 이력, 지급 이력, 사용 이력은 CASCADE 로 함께 삭제
PKG_GRANT.g_bypass := FALSE;
EXCEPTION
    WHEN OTHERS THEN
        PKG_GRANT.g_bypass := FALSE;
        RAISE;
END;
/

-- ---------- ② 트리거 : 지급 정보 등록/변경/삭제 검증 ----------

CREATE OR REPLACE TRIGGER TRG_GRANT_CHECK
BEFORE INSERT OR UPDATE OF grant_status OR DELETE
                 ON BENEFIT_GRANT
                     FOR EACH ROW

DECLARE
v_b    BENEFIT%ROWTYPE;
    v_addr MEMBER.address%TYPE;
    v_cnt  NUMBER;

BEGIN

    -- ==========================================
    -- 1. INSERT : 혜택 응모 검증
    -- ==========================================
    IF INSERTING THEN
        -- 혜택 정보 조회
SELECT *
INTO v_b
FROM BENEFIT
WHERE benefit_no = :NEW.benefit_no;
-- 회원 주소 조회
SELECT address
INTO v_addr
FROM MEMBER
WHERE member_id = :NEW.member_id;

-- 응모 기간 확인
IF v_b.apply_start IS NOT NULL
           AND TRUNC(SYSDATE)
               NOT BETWEEN v_b.apply_start AND v_b.apply_end THEN
            RAISE_APPLICATION_ERROR(
                -20001,
                '응모 기간이 아닌 혜택입니다.'
            );
END IF;

        -- 대상 지역 확인
        IF v_b.target_region IS NOT NULL
           AND INSTR(v_addr, v_b.target_region) = 0 THEN
            RAISE_APPLICATION_ERROR(
                -20003,
                v_b.target_region ||
                ' 지역 거주 회원만 응모할 수 있습니다.'
            );
END IF;

        -- 헌혈 횟수 확인
SELECT COUNT(*)
INTO v_cnt
FROM DONATION
WHERE member_id = :NEW.member_id
  AND (
    v_b.target_type IS NULL
        OR donation_type = v_b.target_type
    );

-- 헌혈 횟수 부족 시 오류 발생
IF v_cnt < v_b.required_count THEN
            RAISE_APPLICATION_ERROR(
                -20002,
                '지급 조건을 충족하지 않습니다. '
                ||
                CASE
                    WHEN v_b.target_type IS NOT NULL
                    THEN v_b.target_type || ' 헌혈 '
                    ELSE '헌혈 '
                END
                ||
                v_b.required_count
                || '회가 필요한데 지금 '
                || v_cnt
                || '회입니다.'
            );
END IF;

        -- 지급 날짜 자동 등록
        :NEW.grant_date := TRUNC(SYSDATE);

        -- 혜택 종류에 따른 지급 상태 자동 설정
        IF v_b.gift_type IN ('모바일 쿠폰', '영화관람권') THEN
            :NEW.grant_status := '지급 완료';
ELSE
            :NEW.grant_status := '지급 대기';
END IF;

    -- ==========================================
    -- 2. UPDATE : 지급 상태 변경 검증
    -- ==========================================
    ELSIF UPDATING THEN
        IF NOT (
            (:OLD.grant_status = '지급 대기'
             AND :NEW.grant_status = '지급 완료')
            OR
            (:OLD.grant_status = '지급 완료'
             AND :NEW.grant_status = '사용 완료')
        ) THEN
            IF :OLD.grant_status = '사용 완료' THEN
                RAISE_APPLICATION_ERROR(
                    -20004,
                    '이미 사용한 혜택입니다.'
                );
ELSE
                RAISE_APPLICATION_ERROR(
                    -20004,
                    '아직 지급되지 않은 혜택은 사용할 수 없습니다.'
                );
END IF;
END IF;

    -- ==========================================
    -- 3. DELETE : 응모 취소 검증
    -- ==========================================
    ELSIF DELETING THEN
        IF NOT PKG_GRANT.g_bypass
           AND :OLD.grant_status <> '지급 대기' THEN
            RAISE_APPLICATION_ERROR(
                -20005,
                '이미 지급된 혜택은 응모를 취소할 수 없습니다.'
            );
END IF;
END IF;
END;
/


-- ---------- ② 트리거 : 사용 처리 시 사용 이력 자동 기록 ----------
CREATE OR REPLACE TRIGGER TRG_GRANT_USAGE
AFTER UPDATE OF grant_status ON BENEFIT_GRANT
    FOR EACH ROW
    WHEN (OLD.grant_status = '지급 완료' AND NEW.grant_status = '사용 완료')
BEGIN
INSERT INTO BENEFIT_USAGE (usage_no, member_id, benefit_no, usage_date)
VALUES (SEQ_USAGE.NEXTVAL, :NEW.member_id, :NEW.benefit_no, SYSDATE);
END;
/

-- ---------- 예시 데이터 ----------
INSERT INTO BENEFIT VALUES (1, '첫 헌혈 환영 선물', 1, NULL, NULL, '기념품', NULL, NULL);
INSERT INTO BENEFIT VALUES (2, '헌혈 10회 달성 기념품', 10, NULL, NULL, '기념품', NULL, NULL);
INSERT INTO BENEFIT VALUES (3, '헌혈유공장 은장 (30회)', 30, NULL, NULL, '유공장', NULL, NULL);
INSERT INTO BENEFIT VALUES (4, '헌혈유공장 금장 (50회)', 50, NULL, NULL, '유공장', NULL, NULL);
INSERT INTO BENEFIT VALUES (5, '혈장 헌혈 5회 감사 쿠폰', 5, NULL, NULL, '모바일 쿠폰', '혈장', NULL);
INSERT INTO BENEFIT VALUES (6, '부산 연말 헌혈 이벤트 영화관람권', 1, DATE '2026-11-01', DATE '2026-12-31', '영화관람권', NULL, '부산');
INSERT INTO BENEFIT VALUES (7, '서울 가을 헌혈 이벤트 커피 쿠폰', 1, DATE '2026-09-01', DATE '2026-10-31', '모바일 쿠폰', NULL, '서울');
INSERT INTO BENEFIT VALUES (8, '겨울철 헌혈 캠페인 쿠폰 (3회)', 3, DATE '2026-12-01', DATE '2027-02-28', '모바일 쿠폰', NULL, NULL);

-- 2026년 12월 10일 기준 신규 헌혈 혜택 데이터
-- 전국
INSERT INTO BENEFIT VALUES (
                               9, '2026년 레드커넥트 연말 결산 EVENT',
                               1, DATE '2026-12-07', DATE '2026-12-20',
                               '상세 확인 필요', NULL, NULL
                           );

INSERT INTO BENEFIT VALUES (
                               10, '해피 홀리데이 프로모션',
                               1, DATE '2026-12-01', DATE '2026-12-31',
                               '상세 확인 필요', NULL, NULL
                           );

-- 경기
INSERT INTO BENEFIT VALUES (
                               11, '[경기] 헌혈하면 2027년 탁상용 달력 증정!',
                               1, DATE '2026-12-07', DATE '2026-12-31',
                               '2027년 탁상용 달력', NULL, '경기'
                           );

-- 인천
INSERT INTO BENEFIT VALUES (
                               12, '[인천] 약속을 지킨 헌혈자분께 따뜻함 나눔!',
                               1, DATE '2026-11-30', DATE '2026-12-20',
                               '상세 확인 필요', NULL, '인천'
                           );

INSERT INTO BENEFIT VALUES (
                               13, '[인천] 올해 마지막 2+1! 일석삼조 이벤트',
                               1, DATE '2026-11-10', DATE '2026-12-31',
                               '기념품 2+1', NULL, '인천'
                           );

-- 서울
INSERT INTO BENEFIT VALUES (
                               14, '[서울중앙] 헌혈하면 산리오캐릭터즈 굿즈',
                               1, DATE '2026-12-03', DATE '2026-12-20',
                               '산리오캐릭터즈 굿즈', NULL, '서울'
                           );

INSERT INTO BENEFIT VALUES (
                               15, '[서울동부] 수험생 특별 혜택 맥세이프 보조배터리',
                               1, DATE '2026-11-19', DATE '2026-12-31',
                               '맥세이프 보조배터리 (수험생 대상)', NULL, '서울'
                           );

INSERT INTO BENEFIT VALUES (
                               16, '[서울중앙] 시원스쿨랩 어학 이벤트',
                               1, DATE '2026-11-16', DATE '2026-12-15',
                               '어학 관련 특별 혜택', NULL, '서울'
                           );

INSERT INTO BENEFIT VALUES (
                               17, '[서울중앙] 2026년 혈소판데이 프로모션',
                               1, DATE '2026-11-12', DATE '2026-12-31',
                               '상세 확인 필요', '혈소판', '서울'
                           );

-- 전북
INSERT INTO BENEFIT VALUES (
                               18, '[전북] 12월 헌혈 프로모션',
                               1, DATE '2026-12-07', DATE '2026-12-13',
                               '상세 확인 필요', NULL, '전북'
                           );

-- 부산
INSERT INTO BENEFIT VALUES (
                               19, '[부산] 하단센터 도서문화상품권 추가 증정',
                               1, DATE '2026-12-05', DATE '2027-01-31',
                               '도서문화상품권 (하단센터)', NULL, '부산'
                           );

INSERT INTO BENEFIT VALUES (
                               20, '[부산] 써브웨이 증정 프로모션 (장전센터)',
                               1, DATE '2026-12-04', DATE '2026-12-31',
                               '써브웨이 혜택 (장전센터)', NULL, '부산'
                           );

INSERT INTO BENEFIT VALUES (
                               21, '[부산] 장민호 에세이 증정 (덕천센터)',
                               1, DATE '2026-12-03', DATE '2026-12-13',
                               '장민호 에세이 (덕천센터)', NULL, '부산'
                           );

INSERT INTO BENEFIT VALUES (
                               22, '[부산] 크리스마스 케이크 만들기 체험',
                               1, DATE '2026-11-23', DATE '2026-12-13',
                               '케이크 만들기 체험 응모', NULL, '부산'
                           );

INSERT INTO BENEFIT VALUES (
                               23, '[부산] 헌혈하면 기념품 1+1+1',
                               1, DATE '2026-11-16', DATE '2026-12-31',
                               '기념품 1+1+1', NULL, '부산'
                           );

INSERT INTO BENEFIT VALUES (
                               24, '[부산] 혈소판 데이 프로모션',
                               1, DATE '2026-11-04', DATE '2026-12-30',
                               '상세 확인 필요', '혈소판', '부산'
                           );

-- 울산
INSERT INTO BENEFIT VALUES (
                               25, '[울산] 2026년 따뜻한 연말 헌혈자 감사 프로모션',
                               1, DATE '2026-11-30', DATE '2026-12-27',
                               '상세 확인 필요', NULL, '울산'
                           );

-- 전남 / 광주
INSERT INTO BENEFIT VALUES (
                               26, '[전남광주] 12월 전혈·혈소판 1+1+1 프로모션',
                               1, DATE '2026-12-07', DATE '2026-12-12',
                               '전혈·혈소판 기념품 1+1+1', NULL, '광주'
                           );

-- 경남
INSERT INTO BENEFIT VALUES (
                               27, '(경남) 2026년 헌혈의집 주유권 추첨 프로모션',
                               1, DATE '2026-11-01', DATE '2026-12-31',
                               '주유권 추첨', NULL, '경남'
                           );

-- 강원
INSERT INTO BENEFIT VALUES (
                               28, '[강원] 원주단구센터 개소 프로모션',
                               1, DATE '2026-11-04', DATE '2026-12-31',
                               '개소 기념 이벤트 응모', NULL, '강원'
                           );

-- 대구 / 경북
INSERT INTO BENEFIT VALUES (
                               29, '[대구경북] 12월 혈소판 헌혈 프로모션',
                               1, DATE '2026-12-01', DATE '2026-12-31',
                               '상세 확인 필요', '혈소판', '대구'
                           );

-- 대전
INSERT INTO BENEFIT VALUES (
                               30, '[대전] 온통대전 마일리지 3,000포인트 지급',
                               1, DATE '2026-11-25', DATE '2026-12-10',
                               '온통대전 마일리지 3,000포인트', NULL, '대전'
                           );

-- 충북
INSERT INTO BENEFIT VALUES (
                               31, '[충북] 기념품 1+1 프로모션',
                               1, DATE '2026-11-30', DATE '2026-12-16',
                               '기념품 1+1', NULL, '충북'
                           );

-- 회원 user01~user20 (비밀번호 1234)과 헌혈 이력. 메모리 모드(MemoryBloodRepository)와 같은 데이터
DECLARE
TYPE t_str IS TABLE OF VARCHAR2(200);
    TYPE t_num IS TABLE OF NUMBER;
    TYPE t_don IS TABLE OF DONATION%ROWTYPE INDEX BY PLS_INTEGER;
    v_names  t_str := t_str('김민수', '이영희', '박지훈', '최수진', '정다은', '강현우', '조은비', '윤서준', '장하늘', '임도윤',
                            '신예린', '권태양', '황보라', '송민재', '배수아', '홍준기', '문서윤', '양지호', '노하은', '서동현');
    v_addrs  t_str := t_str('서울특별시 강남구 테헤란로 12', '부산광역시 부산진구 가야대로 45', '대전광역시 유성구 대학로 99',
                            '인천광역시 남동구 구월로 8', '광주광역시 북구 용봉로 77', '대구광역시 수성구 달구벌대로 210',
                            '울산광역시 남구 삼산로 31', '경기도 수원시 팔달구 효원로 5', '부산광역시 해운대구 센텀로 20',
                            '서울특별시 마포구 월드컵로 101', '대전광역시 서구 둔산로 15', '경기도 성남시 분당구 판교로 33',
                            '인천광역시 연수구 송도과학로 2', '대구광역시 중구 동성로 60', '광주광역시 서구 상무대로 18',
                            '서울특별시 송파구 올림픽로 300', '울산광역시 중구 성안로 11', '부산광역시 사하구 낙동대로 88',
                            '경기도 고양시 일산동구 중앙로 40', '대전광역시 중구 대종로 7');
    v_region t_str := t_str('서울', '부산', '대전', '인천', '광주', '대구', '울산', '경기', '부산', '서울',
                            '대전', '경기', '인천', '대구', '광주', '서울', '울산', '부산', '경기', '대전');
    v_counts t_num := t_num(29, 9, 49, 15, 3, 31, 0, 22, 1, 55, 5, 12, 0, 28, 7, 40, 9, 2, 18, 50);   -- 헌혈 횟수
    v_last   t_str := t_str('2026-10-15', '2026-09-20', '2026-10-01', '2026-08-10', '2026-07-22', '2026-10-28', '2026-01-01',
                            '2026-09-05', '2026-11-02', '2026-10-20', '2026-06-01', '2026-10-10', '2026-01-01', '2026-09-30',
                            '2026-05-15', '2026-10-05', '2026-08-25', '2026-03-10', '2026-07-07', '2026-10-30');      -- 마지막 헌혈일
    v_id  MEMBER.member_id%TYPE;
    v_day DATE;
    v_don t_don;
BEGIN
FOR k IN 1 .. 20 LOOP
        v_id := 'user' || LPAD(k, 2, '0');
INSERT INTO MEMBER VALUES (v_id, '1234', v_names(k),
                           '010-' || LPAD(2000 + (k - 1) * 137, 4, '0') || '-' || LPAD(MOD(5000 + (k - 1) * 311, 10000), 4, '0'), v_addrs(k));

-- 마지막 헌혈일부터 거꾸로 날짜를 만들고 (혈장 다음은 30일, 그 외 60일 간격), 오래된 것부터 INSERT
v_don.DELETE;
v_day := TO_DATE(v_last(k), 'YYYY-MM-DD');
FOR i IN 0 .. v_counts(k) - 1 LOOP
            v_don(i).member_id       := v_id;
            v_don(i).donation_date   := v_day;
            v_don(i).donation_type   := CASE WHEN MOD(i, 3) = 1 THEN '혈장' WHEN MOD(i, 7) = 5 THEN '혈소판' ELSE '전혈' END;
            v_don(i).donation_region := CASE WHEN MOD(i, 5) = 3 THEN '경기' ELSE v_region(k) END;
            v_day := v_day - CASE WHEN MOD(i, 3) = 1 THEN 30 ELSE 60 END;
END LOOP;
FOR i IN REVERSE 0 .. v_counts(k) - 1 LOOP
            INSERT INTO DONATION VALUES (SEQ_DONATION.NEXTVAL, v_id, v_don(i).donation_date,
                                         v_don(i).donation_type, v_don(i).donation_region);
END LOOP;
END LOOP;
END;
/
COMMIT;