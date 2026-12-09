# 헌혈플러스 (12조) DB 적용 안내

프로그램은 Spring Boot 웹 프로젝트입니다. 지금은 `SpringConfig.java`에서 JdbcTemplate(Oracle)로 고정돼 있어서 Oracle이 켜져 있어야 돌아갑니다. 아래 순서대로 DB 만들고 접속 정보만 맞추면 됩니다.

## 1. 스키마 만들기 (SQL Developer)

1. `DB_스크립트/reference_schema.sql`을 열고 **스크립트 실행(F5)** 합니다.
   - 테이블 5개, 시퀀스 3개, 저장 프로시저 2개, 트리거 2개, 예시 데이터가 만들어집니다.
2. 다시 만들 때는 `DB_스크립트/drop_all.sql`을 먼저 실행합니다.

문자 컬럼은 `VARCHAR2(n CHAR)`(글자 수 기준)입니다. 바이트 기준으로 바꾸면 한글이 3바이트라 `ORA-12899`가 납니다.

## 2. 이름을 다르게 만들었다면

`src/main/java/bloodplus/repository/Sql.java` **한 파일만** 고치면 됩니다. 프로그램이 실행하는 SQL이 모두 여기 있습니다.

- SELECT 결과의 컬럼 이름은 `Mappers.java`가 읽습니다. 이름이 다르면 `AS`로 별칭을 맞춰 주세요.
- 저장 프로시저 `SP_FIND_ELIGIBLE_BENEFITS(IN 아이디, OUT SYS_REFCURSOR)`의 커서는 혜택 컬럼 8개와 `my_count`를 돌려줘야 합니다.
- 트리거의 `RAISE_APPLICATION_ERROR(-20001~-20005, '메시지')` 메시지는 화면에 그대로 표시됩니다.

## 3. 접속 설정

`src/main/resources/application.properties`

```
spring.datasource.url=jdbc:oracle:thin:@localhost:1521:XE
# 21c XE 에서 계정이 PDB 에 있으면: jdbc:oracle:thin:@//localhost:1521/XEPDB1
spring.datasource.username=계정
spring.datasource.password=비밀번호
```

`app.repository` 값은 지금 안 씁니다. 저장소를 바꾸려면 `src/main/java/bloodplus/SpringConfig.java`에서 `return` 줄 하나만 남기면 됩니다.

- `JdbcTemplateBloodRepository`: 지금 설정 (Oracle + JdbcTemplate)
- `JdbcBloodRepository`: Oracle + 순수 JDBC
- `MemoryBloodRepository`: DB 없이 메모리로 실행

## 4. 실행

- **IntelliJ**: `build.gradle`을 열고 `BloodplusApplication`을 실행합니다(JDK 17 이상).
- **윈도우, IntelliJ 없이**: `run-windows.cmd`를 더블클릭합니다.
- **맥, IntelliJ 없이**: `run.command`를 더블클릭합니다.
- 브라우저에서 `http://localhost:8080`에 접속하고, 예시 데이터 계정 `user01`~`user20` / `1234`로 로그인합니다.

연결에 실패하면 화면에는 "지금은 서비스에 연결할 수 없어요"가 뜨고, 실제 원인(ORA 코드)은 상단 **SQL 로그** 메뉴에 나옵니다.

## 결과보고서용 코드 위치

| 보고서 항목 | 코드 |
|---|---|
| 6.1 저장 프로시저 | `DB_스크립트/reference_schema.sql`의 `SP_FIND_ELIGIBLE_BENEFITS` |
| 6.2 트리거 | `DB_스크립트/reference_schema.sql`의 `TRG_GRANT_CHECK`, `TRG_GRANT_USAGE` |
| 6.3 PreparedStatement (JdbcTemplate) | `repository/JdbcBloodRepository.java`의 `query`, `update` / `JdbcTemplateBloodRepository.java` |
| 6.4 CallableStatement | 두 저장소의 `callFindEligibleBenefits` (`OracleTypes.CURSOR`로 커서 받기) |
| 6.5 트리거 자동 실행 | 두 저장소의 `insertGrant`(응모), `useGrant`(사용), `deleteGrant`(응모 취소) |

트리거가 막는 장면은 화면에서 이렇게 만들 수 있습니다: 헌혈 9회인 회원으로 "헌혈 10회 달성 기념품"에 응모하면 "헌혈 10회가 필요한데 지금 9회예요"가 뜹니다. 실행 전후 테이블은 SQL Developer에서 `BENEFIT_GRANT`, `BENEFIT_USAGE`를 조회해 캡처하면 됩니다.

자세한 설명은 `README.md`에 있습니다.
