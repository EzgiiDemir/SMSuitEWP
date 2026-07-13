-- 04_realtime_triggers.sql
-- HER firma DB'sinde çalıştırılır. Bu script'ten önce 03_tables_and_procs.sql
-- çalıştırılmış olmalı (EWP_THRESHOLDS + EWP_LogWarning burada kullanılıyor).
--
-- GÜVENLİK: Her trigger TRY/CATCH içindedir — trigger'daki HERHANGİ bir hata
-- müşterinin gerçek satış/stok/cari işlemini ASLA engellemez, sessizce yutulur.

-- ── TRG_EWP_STKLIST_INSERT — stok satırı eklenince: zararına satış / düşük
-- marj / manuel fiyat / yüksek iskonto / sayım farkı / stok seviyesi ─────
CREATE OR ALTER TRIGGER dbo.TRG_EWP_STKLIST_INSERT
ON dbo.STK_LIST
AFTER INSERT
AS
BEGIN
    SET NOCOUNT ON;
    BEGIN TRY
        IF NOT EXISTS (SELECT 1 FROM sys.tables WHERE name = 'EWP_THRESHOLDS') RETURN;

        -- DURDURULDU (07.07.2026): LOSS_SALE/LOW_MARGIN/MANUAL_PRICE_CHANGE
        -- kontrolleri KDV/kur dönüşümü yapmadan ham UNIT_PRICE/COST
        -- karşılaştırması yapıyor — STK_CARD.SELLING_PRICE1_VAT_INCLUDED
        -- alanı gerçek veride 1 (KDV dahil) ve VAT_PERCENT>0 olan 11.000+
        -- üründe bu, marjı olduğundan yüksek gösteriyor (yanlış negatif).
        -- Backend tarafında KDV-hariç + kur-dönüşümlü doğru hesaplama
        -- yapan saatlik servis hazır olunca burası 1'e çevrilecek.
        DECLARE @PriceMarginChecksEnabled BIT = 0;

        DECLARE @MinMarginPercent FLOAT, @MaxDiscountPercent FLOAT,
                @ManualPriceTolerancePercent FLOAT, @InventoryDiffThreshold FLOAT,
                @StockWarningThreshold INT, @SaleDocTypes VARCHAR(200);

        SELECT @MinMarginPercent = MinMarginPercent, @MaxDiscountPercent = MaxDiscountPercent,
               @ManualPriceTolerancePercent = ManualPriceTolerancePercent,
               @InventoryDiffThreshold = InventoryDiffThreshold,
               @StockWarningThreshold = StockWarningThreshold, @SaleDocTypes = SaleDocumentTypes
        FROM dbo.EWP_THRESHOLDS WHERE Id = 1;
        IF @MinMarginPercent IS NULL RETURN;

        DECLARE @Barcode VARCHAR(100), @StkName NVARCHAR(200), @DocumentNo VARCHAR(100),
                @PersonnelCode VARCHAR(50), @DocumentType INT, @Canceled INT,
                @UnitPrice DECIMAL(18,4), @DiscountedUnitPrice DECIMAL(18,4),
                @DiscountPct DECIMAL(18,4), @DiscountPct2 DECIMAL(18,4),
                @AltDiscountPerc DECIMAL(18,4), @CurrentDiscountPerc DECIMAL(18,4),
                @Cost DECIMAL(18,4), @CardCost DECIMAL(18,4), @Quantity DECIMAL(18,4);

        DECLARE cur CURSOR LOCAL FAST_FORWARD FOR
            SELECT BARCODE, STK_NAME, DOCUMENT_NO, PERSONNEL_CODE, DOCUMENT_TYPE, CANCELED,
                   UNIT_PRICE, DISCOUNTED_UNIT_PRICE, DISCOUNT_PERCENTAGE, DISCOUNT_PERCENTAGE2,
                   ALT_DISCOUNT_PERC, CURRENT_DISCOUNT_PERC, COST, CARD_COST, QUANTITY
            FROM inserted WHERE BARCODE IS NOT NULL;

        OPEN cur;
        FETCH NEXT FROM cur INTO @Barcode, @StkName, @DocumentNo, @PersonnelCode, @DocumentType, @Canceled,
              @UnitPrice, @DiscountedUnitPrice, @DiscountPct, @DiscountPct2, @AltDiscountPerc,
              @CurrentDiscountPerc, @Cost, @CardCost, @Quantity;

        DECLARE @Msg NVARCHAR(1000), @Sev VARCHAR(20), @Titl NVARCHAR(200);

        WHILE @@FETCH_STATUS = 0
        BEGIN
            DECLARE @EffCost DECIMAL(18,4) = ISNULL(@CardCost, ISNULL(@Cost, 0));
            DECLARE @EffPrice DECIMAL(18,4) = ISNULL(@DiscountedUnitPrice, @UnitPrice);
            DECLARE @IsSaleDoc BIT = CASE WHEN ',' + @SaleDocTypes + ',' LIKE '%,' + CAST(@DocumentType AS VARCHAR(10)) + ',%' THEN 1 ELSE 0 END;

            IF @DocumentType IN (254, 255)
            BEGIN
                DECLARE @Diff DECIMAL(18,4) = CASE WHEN @DocumentType = 254 THEN @Quantity ELSE -@Quantity END;
                IF ABS(@Diff) >= @InventoryDiffThreshold
                BEGIN
                    SET @Sev  = CASE WHEN ABS(@Diff) >= @InventoryDiffThreshold * 5 THEN 'CRITICAL' ELSE 'WARNING' END;
                    SET @Titl = CASE WHEN @Diff < 0 THEN N'Sayımda eksik bulundu' ELSE N'Sayımda fazla bulundu' END;
                    SET @Msg  = CONCAT(ISNULL(@StkName, @Barcode), N': sayım düzeltmesi ', @Diff, N' adet. Evrak: ', @DocumentNo, N' [gerçek zamanlı]');
                    EXEC dbo.EWP_LogWarning
                        @WarningType = 'INVENTORY_DIFFERENCE', @Severity = @Sev, @Title = @Titl, @Message = @Msg,
                        @EntityType = 'INVENTORY_COUNT', @EntityId = @Barcode,
                        @SourceView = 'TRG_EWP_STKLIST_INSERT', @SourceRecordId = @DocumentNo;
                END
            END
            ELSE IF @Canceled != 1 AND @IsSaleDoc = 1 AND @EffCost > 0
            BEGIN
                IF @PriceMarginChecksEnabled = 1
                BEGIN
                    IF @EffPrice < @EffCost
                    BEGIN
                        SET @Msg = CONCAT(ISNULL(@StkName, @Barcode), N': maliyet ', @EffCost, N', satış ', @EffPrice,
                                          N', evrak ', @DocumentNo, N', kullanıcı ', ISNULL(@PersonnelCode,'-'), N' [gerçek zamanlı]');
                        EXEC dbo.EWP_LogWarning
                            @WarningType = 'LOSS_SALE', @Severity = 'CRITICAL',
                            @Title = N'Satış fiyatı maliyetin altında', @Message = @Msg,
                            @EntityType = 'VOUCHER', @EntityId = @Barcode,
                            @SourceView = 'TRG_EWP_STKLIST_INSERT', @SourceRecordId = @DocumentNo;
                    END
                    ELSE
                    BEGIN
                        DECLARE @Margin DECIMAL(18,4) = (@EffPrice - @EffCost) / @EffCost * 100.0;
                        IF @Margin < @MinMarginPercent
                        BEGIN
                            SET @Msg = CONCAT(ISNULL(@StkName, @Barcode), N': kâr marjı %', CAST(@Margin AS DECIMAL(10,1)),
                                              N' (eşik %', CAST(@MinMarginPercent AS INT), N'), evrak ', @DocumentNo, N' [gerçek zamanlı]');
                            EXEC dbo.EWP_LogWarning
                                @WarningType = 'LOW_MARGIN', @Severity = 'WARNING',
                                @Title = N'Kâr marjı belirlenen oranın altında', @Message = @Msg,
                                @EntityType = 'VOUCHER', @EntityId = @Barcode,
                                @SourceView = 'TRG_EWP_STKLIST_INSERT', @SourceRecordId = @DocumentNo;
                        END
                    END

                    DECLARE @P1 DECIMAL(18,4), @P2 DECIMAL(18,4), @P3 DECIMAL(18,4);
                    SELECT @P1 = SELLING_PRICE1, @P2 = SELLING_PRICE2, @P3 = SELLING_PRICE3
                    FROM dbo.STK_CARD WHERE BARCODES = @Barcode;
                    IF (ISNULL(@P1,0) > 0 OR ISNULL(@P2,0) > 0 OR ISNULL(@P3,0) > 0)
                    BEGIN
                        DECLARE @MatchesAny BIT = 0;
                        IF @P1 > 0 AND ABS(@UnitPrice - @P1) / @P1 * 100.0 <= @ManualPriceTolerancePercent SET @MatchesAny = 1;
                        IF @P2 > 0 AND ABS(@UnitPrice - @P2) / @P2 * 100.0 <= @ManualPriceTolerancePercent SET @MatchesAny = 1;
                        IF @P3 > 0 AND ABS(@UnitPrice - @P3) / @P3 * 100.0 <= @ManualPriceTolerancePercent SET @MatchesAny = 1;
                        IF @MatchesAny = 0
                        BEGIN
                            SET @Msg = CONCAT(ISNULL(@StkName, @Barcode), N': satış fiyatı ', @UnitPrice,
                                              N', standart fiyatlardan farklı, evrak ', @DocumentNo, N' [gerçek zamanlı]');
                            EXEC dbo.EWP_LogWarning
                                @WarningType = 'MANUAL_PRICE_CHANGE', @Severity = 'WARNING',
                                @Title = N'Manuel fiyat değişikliği', @Message = @Msg,
                                @EntityType = 'VOUCHER', @EntityId = @Barcode,
                                @SourceView = 'TRG_EWP_STKLIST_INSERT', @SourceRecordId = @DocumentNo;
                        END
                    END
                END -- @PriceMarginChecksEnabled

                DECLARE @DiscountPctEff DECIMAL(18,4);
                IF @DiscountedUnitPrice IS NOT NULL AND @UnitPrice > 0
                    SET @DiscountPctEff = (1 - @DiscountedUnitPrice / @UnitPrice) * 100.0;
                ELSE
                    SELECT @DiscountPctEff = MAX(v) FROM (VALUES
                        (ISNULL(@DiscountPct,0)),(ISNULL(@DiscountPct2,0)),
                        (ISNULL(@AltDiscountPerc,0)),(ISNULL(@CurrentDiscountPerc,0))) AS D(v);

                IF @DiscountPctEff > @MaxDiscountPercent
                BEGIN
                    DECLARE @PersonnelOrUnknown VARCHAR(50) = ISNULL(@PersonnelCode, N'BİLİNMEYEN');
                    SET @Msg = CONCAT(N'Kullanıcı ', @PersonnelOrUnknown, N': ', ISNULL(@StkName,@Barcode),
                                      N' ürününde %', CAST(@DiscountPctEff AS DECIMAL(10,1)), N' indirim (eşik %',
                                      CAST(@MaxDiscountPercent AS INT), N'), evrak ', @DocumentNo, N' [gerçek zamanlı]');
                    EXEC dbo.EWP_LogWarning
                        @WarningType = 'HIGH_DISCOUNT', @Severity = 'WARNING',
                        @Title = N'Yüksek iskonto', @Message = @Msg,
                        @EntityType = 'PERSONNEL', @EntityId = @PersonnelOrUnknown,
                        @SourceView = 'TRG_EWP_STKLIST_INSERT', @SourceRecordId = @DocumentNo;
                END
            END

            DECLARE @CurrentStock DECIMAL(18,4);
            SELECT @CurrentStock = SUM(IN_QUANTITY) - SUM(OUT_QUANTITY)
            FROM dbo.STOCK_DEPOT_QUANTITY WHERE BARCODE = @Barcode;

            IF @CurrentStock IS NOT NULL AND @CurrentStock < @StockWarningThreshold
            BEGIN
                DECLARE @WType VARCHAR(50) = CASE WHEN @CurrentStock < 0 THEN 'NEGATIVE_STOCK' ELSE 'LOW_STOCK' END;
                SET @Sev  = CASE WHEN @CurrentStock < 0 THEN 'CRITICAL' ELSE 'WARNING' END;
                SET @Titl = CASE WHEN @CurrentStock < 0 THEN N'Stok eksiye düştü' ELSE N'Minimum stok seviyesinin altında' END;
                SET @Msg  = CONCAT(ISNULL(@StkName, @Barcode), N': mevcut stok ', @CurrentStock,
                                  N' (eşik ', @StockWarningThreshold, N') [gerçek zamanlı]');
                EXEC dbo.EWP_LogWarning
                    @WarningType = @WType, @Severity = @Sev, @Title = @Titl, @Message = @Msg,
                    @EntityType = 'STOCK', @EntityId = @Barcode,
                    @SourceView = 'TRG_EWP_STKLIST_INSERT', @SourceRecordId = @Barcode;
            END

            FETCH NEXT FROM cur INTO @Barcode, @StkName, @DocumentNo, @PersonnelCode, @DocumentType, @Canceled,
                  @UnitPrice, @DiscountedUnitPrice, @DiscountPct, @DiscountPct2, @AltDiscountPerc,
                  @CurrentDiscountPerc, @Cost, @CardCost, @Quantity;
        END
        CLOSE cur;
        DEALLOCATE cur;
    END TRY
    BEGIN CATCH
        IF CURSOR_STATUS('local','cur') >= -1
        BEGIN
            IF CURSOR_STATUS('local','cur') = 1 CLOSE cur;
            DEALLOCATE cur;
        END
    END CATCH
END
GO

-- ── TRG_EWP_VOUCHER_CANCEL — fiş CANCELED=1 olunca aynı gün/kullanıcı ────
-- iptal sayısını anında kontrol eder.
CREATE OR ALTER TRIGGER dbo.TRG_EWP_VOUCHER_CANCEL
ON dbo.VOUCHER
AFTER UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    BEGIN TRY
        IF NOT EXISTS (SELECT 1 FROM sys.tables WHERE name = 'EWP_THRESHOLDS') RETURN;
        IF NOT UPDATE(CANCELED) RETURN;

        DECLARE @MaxCancels INT;
        SELECT @MaxCancels = MaxCancelsPerUserPerDay FROM dbo.EWP_THRESHOLDS WHERE Id = 1;
        IF @MaxCancels IS NULL RETURN;

        DECLARE @PersonnelCode VARCHAR(50), @IssueDate DATETIME;
        DECLARE cur CURSOR LOCAL FAST_FORWARD FOR
            SELECT i.PERSONNEL_CODE, i.ISSUE_DATE
            FROM inserted i INNER JOIN deleted d ON i.VOUCHER_NO = d.VOUCHER_NO
            WHERE i.CANCELED = 1 AND ISNULL(d.CANCELED,0) != 1 AND i.PERSONNEL_CODE IS NOT NULL;

        DECLARE @Msg NVARCHAR(1000), @SrcId VARCHAR(150);

        OPEN cur;
        FETCH NEXT FROM cur INTO @PersonnelCode, @IssueDate;
        WHILE @@FETCH_STATUS = 0
        BEGIN
            DECLARE @CancelCount INT, @TotalAmount DECIMAL(18,4);
            SELECT @CancelCount = COUNT(*), @TotalAmount = SUM(TOTAL_CHARGE)
            FROM dbo.VOUCHER
            WHERE PERSONNEL_CODE = @PersonnelCode AND CANCELED = 1
              AND CAST(ISSUE_DATE AS DATE) = CAST(@IssueDate AS DATE);

            IF @CancelCount > @MaxCancels
            BEGIN
                SET @Msg = CONCAT(N'Kullanıcı ', @PersonnelCode, N', ', CONVERT(VARCHAR(10), @IssueDate, 104),
                                  N' tarihinde ', @CancelCount, N' fiş iptal etti (eşik ', @MaxCancels,
                                  N'), toplam ', @TotalAmount, N' [gerçek zamanlı]');
                SET @SrcId = CONCAT(@PersonnelCode, '_', CONVERT(VARCHAR(8), @IssueDate, 112));
                EXEC dbo.EWP_LogWarning
                    @WarningType = 'VOUCHER_CANCEL_ANOMALY', @Severity = 'WARNING',
                    @Title = N'Fiş iptali anormalliği', @Message = @Msg,
                    @EntityType = 'PERSONNEL', @EntityId = @PersonnelCode,
                    @SourceView = 'TRG_EWP_VOUCHER_CANCEL', @SourceRecordId = @SrcId;
            END

            FETCH NEXT FROM cur INTO @PersonnelCode, @IssueDate;
        END
        CLOSE cur; DEALLOCATE cur;
    END TRY
    BEGIN CATCH
        IF CURSOR_STATUS('local','cur') >= -1
        BEGIN
            IF CURSOR_STATUS('local','cur') = 1 CLOSE cur;
            DEALLOCATE cur;
        END
    END CATCH
END
GO

-- ── TRG_EWP_CURRENT_TRANSACTION — cari hareket eklenince/güncellenince ───
-- kredi limiti ve vadesi geçmiş borç anında kontrol edilir.
CREATE OR ALTER TRIGGER dbo.TRG_EWP_CURRENT_TRANSACTION
ON dbo.CURRENT_TRANSACTION
AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    BEGIN TRY
        IF NOT EXISTS (SELECT 1 FROM sys.tables WHERE name = 'EWP_THRESHOLDS') RETURN;

        DECLARE @CurrentCode VARCHAR(50), @Msg NVARCHAR(1000);
        DECLARE cur CURSOR LOCAL FAST_FORWARD FOR
            SELECT DISTINCT CURRENT_CODE FROM inserted WHERE CURRENT_CODE IS NOT NULL;
        OPEN cur;
        FETCH NEXT FROM cur INTO @CurrentCode;
        WHILE @@FETCH_STATUS = 0
        BEGIN
            DECLARE @Balance DECIMAL(18,4), @CreditLimit DECIMAL(18,4), @DueDays INT, @CustomerName NVARCHAR(200);
            SELECT @Balance = BAKİYE, @CreditLimit = KREDİ_LİMİTİ, @DueDays = VADE_SÜRESİ, @CustomerName = CARİ_İSMİ
            FROM dbo.CURRENT_CARD_VIEW WHERE CARİ_KODU = @CurrentCode;

            IF @CreditLimit > 0 AND @Balance > @CreditLimit
            BEGIN
                SET @Msg = CONCAT(ISNULL(@CustomerName, @CurrentCode), N': bakiye ', @Balance,
                                  N', kredi limiti ', @CreditLimit, N' [gerçek zamanlı]');
                EXEC dbo.EWP_LogWarning
                    @WarningType = 'CUSTOMER_RISK', @Severity = 'CRITICAL',
                    @Title = N'Cari kredi limiti aşıldı', @Message = @Msg,
                    @EntityType = 'CUSTOMER', @EntityId = @CurrentCode,
                    @SourceView = 'TRG_EWP_CURRENT_TRANSACTION', @SourceRecordId = @CurrentCode;
            END

            DECLARE @OverdueCount INT, @OverdueTotal DECIMAL(18,4), @MaxDaysOverdue INT;
            SELECT @OverdueCount = COUNT(*), @OverdueTotal = SUM(REMAINDER_AMOUNT),
                   @MaxDaysOverdue = MAX(DATEDIFF(DAY, DATEADD(DAY, ISNULL(@DueDays,0), TRANSACTION_DATE), GETDATE()))
            FROM dbo.CURRENT_TRANSACTION
            WHERE CURRENT_CODE = @CurrentCode AND REMAINDER_AMOUNT > 0
              AND TRANSACTION_DATE IS NOT NULL
              AND DATEADD(DAY, ISNULL(@DueDays,0), TRANSACTION_DATE) < GETDATE();

            IF ISNULL(@OverdueCount,0) > 0
            BEGIN
                SET @Msg = CONCAT(ISNULL(@CustomerName, @CurrentCode), N': ', @OverdueCount,
                                  N' adet vadesi geçmiş evrak, toplam ', @OverdueTotal,
                                  N', en eski gecikme ', @MaxDaysOverdue, N' gün [gerçek zamanlı]');
                EXEC dbo.EWP_LogWarning
                    @WarningType = 'CUSTOMER_RISK', @Severity = 'CRITICAL',
                    @Title = N'Vadesi geçmiş borç var', @Message = @Msg,
                    @EntityType = 'CUSTOMER', @EntityId = @CurrentCode,
                    @SourceView = 'TRG_EWP_CURRENT_TRANSACTION', @SourceRecordId = @CurrentCode;
            END

            FETCH NEXT FROM cur INTO @CurrentCode;
        END
        CLOSE cur; DEALLOCATE cur;
    END TRY
    BEGIN CATCH
        IF CURSOR_STATUS('local','cur') >= -1
        BEGIN
            IF CURSOR_STATUS('local','cur') = 1 CLOSE cur;
            DEALLOCATE cur;
        END
    END CATCH
END
GO

-- ── TRG_EWP_BANK_TRANS — banka işlemi eklenince iade/aykırı tutar ────────
-- anında kontrol edilir.
CREATE OR ALTER TRIGGER dbo.TRG_EWP_BANK_TRANS
ON dbo.BANK_TRANS_HEADER
AFTER INSERT
AS
BEGIN
    SET NOCOUNT ON;
    BEGIN TRY
        IF NOT EXISTS (SELECT 1 FROM sys.tables WHERE name = 'EWP_THRESHOLDS') RETURN;

        DECLARE @Multiplier FLOAT;
        SELECT @Multiplier = BankAnomalyMultiplier FROM dbo.EWP_THRESHOLDS WHERE Id = 1;
        IF @Multiplier IS NULL RETURN;

        DECLARE @DocNo VARCHAR(100), @BankCode VARCHAR(50), @TotalCharge DECIMAL(18,4), @Returned BIT, @Msg NVARCHAR(1000);
        DECLARE cur CURSOR LOCAL FAST_FORWARD FOR
            SELECT DOC_NO, BANK_CODE, TOTAL_CHARGE, RETURNED FROM inserted WHERE DOC_NO IS NOT NULL;
        OPEN cur;
        FETCH NEXT FROM cur INTO @DocNo, @BankCode, @TotalCharge, @Returned;
        WHILE @@FETCH_STATUS = 0
        BEGIN
            IF @Returned = 1
            BEGIN
                SET @Msg = CONCAT(N'Evrak ', @DocNo, N' (banka ', ISNULL(@BankCode,'-'), N'): ', @TotalCharge,
                                  N' tutarlı işlem iade edildi [gerçek zamanlı]');
                EXEC dbo.EWP_LogWarning
                    @WarningType = 'BANK_TRANSACTION_ANOMALY', @Severity = 'CRITICAL',
                    @Title = N'Banka işlemi iade/reddedildi', @Message = @Msg,
                    @EntityType = 'BANK_TRANSACTION', @EntityId = @DocNo,
                    @SourceView = 'TRG_EWP_BANK_TRANS', @SourceRecordId = @DocNo;
            END
            ELSE
            BEGIN
                DECLARE @Median DECIMAL(18,4);
                SELECT TOP 1 @Median = TOTAL_CHARGE FROM (
                    SELECT TOTAL_CHARGE, PERCENT_RANK() OVER (ORDER BY TOTAL_CHARGE) AS pr
                    FROM dbo.BANK_TRANS_HEADER
                    WHERE TRANS_DATE >= DATEADD(DAY, -30, GETDATE())
                ) x WHERE pr >= 0.5 ORDER BY pr ASC;

                IF ISNULL(@Median,0) > 0 AND @TotalCharge >= @Median * @Multiplier
                BEGIN
                    SET @Msg = CONCAT(N'Evrak ', @DocNo, N' (banka ', ISNULL(@BankCode,'-'), N'): ', @TotalCharge,
                                      N' tutarı, medyanın (', @Median, N') ', CAST(@TotalCharge/@Median AS DECIMAL(10,0)),
                                      N' katı [gerçek zamanlı]');
                    EXEC dbo.EWP_LogWarning
                        @WarningType = 'BANK_TRANSACTION_ANOMALY', @Severity = 'WARNING',
                        @Title = N'Olağandışı yüksek tutarlı banka işlemi', @Message = @Msg,
                        @EntityType = 'BANK_TRANSACTION', @EntityId = @DocNo,
                        @SourceView = 'TRG_EWP_BANK_TRANS', @SourceRecordId = @DocNo;
                END
            END
            FETCH NEXT FROM cur INTO @DocNo, @BankCode, @TotalCharge, @Returned;
        END
        CLOSE cur; DEALLOCATE cur;
    END TRY
    BEGIN CATCH
        IF CURSOR_STATUS('local','cur') >= -1
        BEGIN
            IF CURSOR_STATUS('local','cur') = 1 CLOSE cur;
            DEALLOCATE cur;
        END
    END CATCH
END
GO

-- ── TRG_EWP_PRICEGROUP — fiyat grubu satırı eklenince/güncellenince ──────
-- katalog fiyatı maliyet/marj karşılaştırması anında yapılır. Tablo yoksa
-- (her müşteride bu modül olmayabilir) bu TEK ifade hata verip 05 script'i
-- devam etmesi engellenmez (CREATE TRIGGER hata verirse önceki triggerlar
-- zaten kurulmuş olur).
CREATE OR ALTER TRIGGER dbo.TRG_EWP_PRICEGROUP
ON dbo.STK_PRICE_GROUP_DETAIL
AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    BEGIN TRY
        -- DURDURULDU (07.07.2026): fiyat grubu şu aşamada kapsam dışı +
        -- KDV/kur dönüşümü olmadan maliyet karşılaştırıyor (bilinen sorun).
        RETURN;

        IF NOT EXISTS (SELECT 1 FROM sys.tables WHERE name = 'EWP_THRESHOLDS') RETURN;

        DECLARE @MinMarginPercent FLOAT;
        SELECT @MinMarginPercent = MinMarginPercent FROM dbo.EWP_THRESHOLDS WHERE Id = 1;
        IF @MinMarginPercent IS NULL RETURN;

        DECLARE @Barcode VARCHAR(100), @GroupCode VARCHAR(50), @SpecialPrice DECIMAL(18,4), @Msg NVARCHAR(1000), @EntId VARCHAR(150);
        DECLARE cur CURSOR LOCAL FAST_FORWARD FOR
            SELECT BARCODE, PRICE_GROUP_CODE, SPECIAL_PRICE FROM inserted WHERE BARCODE IS NOT NULL;
        OPEN cur;
        FETCH NEXT FROM cur INTO @Barcode, @GroupCode, @SpecialPrice;
        WHILE @@FETCH_STATUS = 0
        BEGIN
            DECLARE @Cost DECIMAL(18,4), @ProductName NVARCHAR(200), @GroupName NVARCHAR(200);
            SELECT @Cost = COST, @ProductName = EXPLANATION FROM dbo.STK_CARD WHERE BARCODES = @Barcode;
            SELECT @GroupName = PRICE_GROUP_NAME FROM dbo.STK_PRICE_GROUP WHERE PRICE_GROUP_CODE = @GroupCode;
            SET @EntId = CONCAT(@Barcode, '_', @GroupCode);

            IF ISNULL(@Cost,0) > 0 AND ISNULL(@SpecialPrice,0) > 0
            BEGIN
                IF @SpecialPrice < @Cost
                BEGIN
                    SET @Msg = CONCAT(ISNULL(@ProductName,@Barcode), N' (', @Barcode, N'): grup ', ISNULL(@GroupName,@GroupCode),
                                      N' fiyatı ', @SpecialPrice, N', maliyet ', @Cost, N' [gerçek zamanlı]');
                    EXEC dbo.EWP_LogWarning
                        @WarningType = 'PRICE_GROUP_ANOMALY', @Severity = 'CRITICAL',
                        @Title = N'Fiyat grubu fiyatı maliyetin altında', @Message = @Msg,
                        @EntityType = 'PRICE_GROUP', @EntityId = @EntId,
                        @SourceView = 'TRG_EWP_PRICEGROUP', @SourceRecordId = @Barcode;
                END
                ELSE
                BEGIN
                    DECLARE @Margin DECIMAL(18,4) = (@SpecialPrice - @Cost) / @Cost * 100.0;
                    IF @Margin < @MinMarginPercent
                    BEGIN
                        SET @Msg = CONCAT(ISNULL(@ProductName,@Barcode), N' (', @Barcode, N'): grup ', ISNULL(@GroupName,@GroupCode),
                                          N' kâr marjı %', CAST(@Margin AS DECIMAL(10,1)),
                                          N' (eşik %', CAST(@MinMarginPercent AS INT), N') [gerçek zamanlı]');
                        EXEC dbo.EWP_LogWarning
                            @WarningType = 'PRICE_GROUP_ANOMALY', @Severity = 'WARNING',
                            @Title = N'Fiyat grubu düşük kâr marjı', @Message = @Msg,
                            @EntityType = 'PRICE_GROUP', @EntityId = @EntId,
                            @SourceView = 'TRG_EWP_PRICEGROUP', @SourceRecordId = @Barcode;
                    END
                END
            END
            FETCH NEXT FROM cur INTO @Barcode, @GroupCode, @SpecialPrice;
        END
        CLOSE cur; DEALLOCATE cur;
    END TRY
    BEGIN CATCH
        IF CURSOR_STATUS('local','cur') >= -1
        BEGIN
            IF CURSOR_STATUS('local','cur') = 1 CLOSE cur;
            DEALLOCATE cur;
        END
    END CATCH
END
GO
