package aura.types;

import haxe.ds.Vector;

import kha.arrays.Float32Array;

import aura.Types.AtomicInt;

// TODO: Make generic in some way
@:nullSafety(StrictThreaded)
class SwapBuffer {
	static final ROW_COUNT = 2;

	public final length: Int;

	// https://www.usenix.org/legacy/publications/library/proceedings/usenix02/full_papers/huang/huang_html/node8.html
	public final data: Vector<Vector<Float32Array>>;
	final readerCount: Vector<AtomicInt>;
	final newerBuf: Vector<AtomicInt>;

	var latestWriteRow: AtomicInt = new AtomicInt(0);
	var curWriteBufIdx: AtomicInt = new AtomicInt(0);
	var curWriteRowIdx: AtomicInt = new AtomicInt(0);
	var curReadRowIdx: AtomicInt = new AtomicInt(0);

	public function new(length: Int) {
		this.length = length;

		this.data = new Vector(ROW_COUNT);
		for (i in 0...ROW_COUNT) {
			data[i] = new Vector(ROW_COUNT);
			for (j in 0...ROW_COUNT) {
				data[i][j] = new Float32Array(length);
			}
		}

		this.readerCount = new Vector(ROW_COUNT);
		for (i in 0...ROW_COUNT) {
			readerCount[i] = new AtomicInt(0);
		}

		this.newerBuf = new Vector(ROW_COUNT);
		for (i in 0...ROW_COUNT) {
			newerBuf[i] = new AtomicInt(0);
		}
	}

	public inline function beginRead() {
		curReadRowIdx = latestWriteRow;

		#if cpp
			/*
				The following is very ugly but required at the moment due to the
				hxcpp codegen.

				Accessing an element of haxe.ds.Vector or Array type calls a C++
				function that returns the item by value instead of a reference,
				but atomicInc() needs a pointer to the value in the vector/array.
				Using cpp.Pointer.addressOf(someVectorType[index]) also does not
				work for this reason, as the index access does not return an
				L-value to which we could get a pointer.

				There is cpp.Pointer.arrayElem() (wrapping around
				cpp.Pointer.nativeArrayElem()), which would work in most cases,
				but cpp.AtomicInt is a typedef for volatile int and arrayElem()
				wants to convert the pointer to void * which would drop the
				volatile. This is not allowed in C++ and thus does not compile.

				Therefore, we obtain the pointer ourselves even if this means
				that we must rely on Haxe/hxcpp internals...
			*/
			final ptr: cpp.Pointer<cpp.AtomicInt> = (untyped __cpp__("::cpp::Pointer_obj::addressOf({0}->__unsafe_get({1}))", readerCount.toData(), curReadRowIdx.load()));
			cpp.AtomicInt.atomicInc(ptr);
		#else
			// Put array access in parentheses to make compiler happy in case of HL: "Don't know how to cast i32 to array"
			(readerCount[curReadRowIdx.load()])++;
		#end
	}

	public inline function endRead() {
		#if cpp
			final ptr: cpp.Pointer<cpp.AtomicInt> = (untyped __cpp__("::cpp::Pointer_obj::addressOf({0}->__unsafe_get({1}))", readerCount.toData(), curReadRowIdx.load()));
			cpp.AtomicInt.atomicDec(ptr);
		#else
			(readerCount[curReadRowIdx.load()])--;
		#end
	}

	public inline function read(dst: Float32Array, dstStart: Int, srcStart: Int, length: Int) {
		final bufIdx = newerBuf[curReadRowIdx.load()];
		for (i in 0...length) {
			dst[dstStart + i] = data[curReadRowIdx.load()][bufIdx.load()][srcStart + i];
		}
	}

	public inline function beginWrite() {
		for (i in 0...ROW_COUNT) {
			if (readerCount[i].load() == 0) {
				curWriteRowIdx.store(i);
				break;
			}
		}

		// Select the least current row buffer
		curWriteBufIdx.store(1 - newerBuf[curWriteRowIdx.load()].load());
	}

	public inline function endWrite() {
		newerBuf[curWriteRowIdx.load()].store(curWriteBufIdx.load());
		latestWriteRow = curWriteRowIdx;
	}

	public inline function write(src: Float32Array, srcStart: Int, dstStart: Int, length: Int = -1) {
		if (length == -1) {
			length = src.length - srcStart;
		}
		for (i in srcStart...srcStart + length) {
			data[curWriteRowIdx.load()][curWriteBufIdx.load()][dstStart + i] = src[i]; // TODO: Investigate possible memory leaks through allocating
		}
	}

	public inline function writeVecF(src: Vector<Float>, srcStart: Int, dstStart: Int, length: Int = -1) {
		if (length == -1) {
			length = src.length - srcStart;
		}
		for (i in srcStart...srcStart + length) {
			data[curWriteRowIdx.load()][curWriteBufIdx.load()][dstStart + i] = src[i];
		}
	}

	public inline function writeZero(dstStart: Int, dstEnd: Int) {
		for (i in dstStart...dstEnd) {
			data[curWriteRowIdx.load()][curWriteBufIdx.load()][i] = 0;
		}
	}
}
