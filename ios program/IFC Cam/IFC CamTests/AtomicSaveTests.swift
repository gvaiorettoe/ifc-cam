//
//  AtomicSaveTests.swift
//  IFC CamTests
//
//  计划 F1 验证：
//  ① 连拍 100 张无半截文件、记录与文件一一对应（testHundredCapturesNoCorruption）
//  ② 保存中途强杀进程，重启恢复后无孤儿文件/记录（testKillMidSaveRecovery）
//

import Foundation
import GRDB
import Testing
@testable import IFC_Cam

@Suite("F1 拍摄可靠保存")
struct AtomicSaveTests {

    private func makeTempDirectory() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("ifccam-f1", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
    }

    private func cleanup(_ dir: URL) {
        try? FileManager.default.removeItem(at: dir)
    }

    @Test("连拍 100 张：无半截文件，记录与文件一一对应")
    func hundredCapturesNoCorruption() throws {
        let dir = makeTempDirectory()
        defer { cleanup(dir) }
        let store = try PhotoStore(directory: dir)

        let start = Date()
        for i in 0..<100 {
            let data = try TestImageFactory.makeHEIF(index: i)
            _ = try store.savePhoto(
                data: data,
                orientation: Int32(1 + i % 8),
                width: Int32(TestImageFactory.width),
                height: Int32(TestImageFactory.height)
            )
        }
        let elapsed = Date().timeIntervalSince(start)

        #expect(try store.count() == 100)

        let report = try store.verify()
        #expect(report.recordCount == 100)
        #expect(report.fileCount == 100)
        #expect(report.tmpCount == 0)
        #expect(report.recordsMissingFile.isEmpty)
        #expect(report.filesMissingRecord.isEmpty)
        #expect(report.corruptFiles.isEmpty)

        for record in try store.allPhotos() {
            let data = try Data(contentsOf: store.fileURL(for: record))
            #expect(
                TestImageFactory.isCompleteImageFile(data),
                "\(record.fileName) 解码不完整（半截文件）"
            )
        }

        print("[F1] 100 张合成 HEIF（\(TestImageFactory.width)x\(TestImageFactory.height)）生成+保存耗时 \(String(format: "%.2f", elapsed)) 秒")
    }

    @Test("写盘后提交前强杀（5 个随机点位）：重启恢复后孤儿计数为 0", arguments: [7, 23, 42, 68, 91])
    func killMidSaveRecovery(crashAt: Int) throws {
        let dir = makeTempDirectory()
        defer { cleanup(dir) }

        var store: PhotoStore? = try PhotoStore(directory: dir)
        var index = -1
        store?.phaseHook = { phase in
            // 在 rename 完成、DB 提交之前模拟 kill -9
            if phase == .renamed, index == crashAt {
                throw InjectedCrash(phase: phase)
            }
        }

        for i in 0...crashAt {
            index = i
            let data = try TestImageFactory.makeHEIF(index: i)
            if i == crashAt {
                #expect(throws: InjectedCrash.self) {
                    _ = try store?.savePhoto(data: data)
                }
            } else {
                _ = try store?.savePhoto(data: data)
            }
        }
        store = nil // 进程被杀，旧实例随进程消失

        // 另留一份 tmp 写入中途的残留
        try Data("partial-heic".utf8).write(to: dir.appendingPathComponent("tmp_deadbeef"))

        // 模拟重启：新实例 + 启动恢复
        let reopened = try PhotoStore(directory: dir)
        let recovery = try reopened.recover()
        #expect(recovery.removedTmpFiles == 1)
        #expect(recovery.orphanFiles == 1)   // rename 后未提交的照片文件
        #expect(recovery.orphanRecords == 0)

        let report = try reopened.verify()
        #expect(report.recordCount == crashAt)
        #expect(report.fileCount == crashAt)
        #expect(report.tmpCount == 0)
        #expect(report.recordsMissingFile.isEmpty)
        #expect(report.filesMissingRecord.isEmpty)
        #expect(report.corruptFiles.isEmpty)
    }

    @Test("tmp 写入阶段强杀：重启清除 tmp 残留，已提交数据无损")
    func killDuringTmpWrite() throws {
        let dir = makeTempDirectory()
        defer { cleanup(dir) }

        var store: PhotoStore? = try PhotoStore(directory: dir)
        for i in 0..<5 {
            _ = try store?.savePhoto(data: TestImageFactory.makeHEIF(index: i))
        }

        store?.phaseHook = { phase in
            if phase == .tmpWritten {
                throw InjectedCrash(phase: phase)
            }
        }
        #expect(throws: InjectedCrash.self) {
            _ = try store?.savePhoto(data: TestImageFactory.makeHEIF(index: 99))
        }
        store = nil

        let reopened = try PhotoStore(directory: dir)
        let recovery = try reopened.recover()
        #expect(recovery.removedTmpFiles == 1)
        #expect(recovery.orphanFiles == 0)
        #expect(recovery.orphanRecords == 0)
        #expect(try reopened.count() == 5)

        let report = try reopened.verify()
        #expect(report.corruptFiles.isEmpty)
        #expect(report.tmpCount == 0)
    }

    @Test("DB 提交失败整体回滚：正式文件被删除且无记录")
    func dbFailureRollsBackFile() throws {
        let dir = makeTempDirectory()
        defer { cleanup(dir) }

        let store = try PhotoStore(directory: dir)
        // 破坏表结构以强制 INSERT 失败
        try store.dbPool.write { db in
            try db.execute(sql: "DROP TABLE photos")
        }

        var thrown = false
        do {
            _ = try store.savePhoto(data: TestImageFactory.makeHEIF(index: 0))
        } catch {
            thrown = true
        }
        #expect(thrown)

        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        #expect(names.filter { $0.hasSuffix(".heic") }.isEmpty)
        #expect(names.filter { $0.hasPrefix("tmp_") }.isEmpty)
    }
}
